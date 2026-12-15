require "test_helper"
require "json"
require "open3"
require "rbconfig"

class ReapplyGroupsTest < Minitest::Test
  include MembershipFixtures

  OLD = File.expand_path("../legacy/nzffa", __dir__)
  Subscriber = Reports::Subscriber
  Member = Members::Member

  # NZFFA's groups as its settings named them, and as they'd sit in the
  # tree: the members group (its "full membership" group, 232) holding
  # Branches, Action groups, the marketplace group and the magazine groups.
  SETTINGS = { past_members: 237, non_renewed_members: 238, non_renewed_fft_members: 236, resigned_members: 239,
               fft_marketplace: 229, fft_newsletter: 230, tg_magazine_new_zealand: 80, tgm_australia: 81,
               tgm_everywhere_else: 82, full_membership: 232, small_scale_forest_grower_newsletter: 255 }.freeze
  BRANCHES = [11, 12, 13].freeze
  ACTION_GROUPS = [301, 302].freeze
  TREE = Groups.new([
    { id: 232, name: "Members" }, { id: 101, name: "Branches", ancestry: "232" }, { id: 102, name: "Action groups", ancestry: "232" },
    *BRANCHES.map { { id: _1, name: "Branch #{_1}", ancestry: "232/101" } },
    *ACTION_GROUPS.map { { id: _1, name: "Action group #{_1}", ancestry: "232/102" } },
    { id: 229, name: "Farm Forestry Timbers", ancestry: "232" }, { id: 103, name: "Magazine", ancestry: "232" },
    *[80, 81, 82].map { { id: _1, name: "Magazine #{_1}", ancestry: "232/103" } }
  ].map { Groups::Group.new(**_1) })
  ORG = { "membership.name" => "NZFFA", "membership.website" => "https://www.nzffa.org.nz",
          "membership.sender_email" => "noreply@nzffa.org.nz", "membership.secretary_group_id" => "219",
          "membership.members_group_id" => "232", "membership.past_members_group_id" => "237",
          "membership.non_renewed_members_group_id" => "238", "membership.resigned_group_id" => "239",
          "membership.non_members_group_id" => "255" }.freeze

  Y = Date.today.year
  L = Y - 1
  def self.day(year, md) = "#{year}-#{md}"

  # Readers: id, group ids, and subscriptions as [id, begins, expires,
  # paid?, cancelled?, subscription groups, magazine delivery]. The
  # active one is the subscription active today.
  READERS = [
    [41, [237, 12, 999, 238], [[1, day(Y, "01-01"), day(Y, "12-31"), true, false, [12, 302], "new_zealand"]]],
    [42, [12, 232, 80, 999], [[2, day(L, "01-01"), day(L, "06-30"), true, false, [12], "new_zealand"]]],
    [43, [13, 232], [[3, day(L - 1, "01-02"), day(L, "01-01"), true, false, [13], nil]]],
    [44, [301], [[4, day(L, "01-01"), day(L, "12-31"), false, false, [301], nil]]],
    [45, [239, 12, 232, 238], [[5, day(L, "01-01"), day(L, "12-31"), true, false, [12], nil]]],
    [46, [999], []],
    [47, [255, 230, 229], [[7, day(Y, "01-01"), day(Y, "12-31"), true, false, [229, 11], "australia"]]],
    [48, [229, 13], [[8, day(L - 2, "01-01"), day(L - 2, "12-31"), true, false, [229, 13], nil]]],
    [49, [11], [[9, day(L, "01-01"), day(L, "12-31"), true, true, [11], nil]]],
    [50, [12, 237], [[10, day(L, "01-01"), day(L, "12-31"), true, false, [12], nil],
                     [11, day(Y, "01-01"), day(Y, "12-31"), true, false, [13], "everywhere_else"]]]
  ].freeze

  # Runs the old button and AppliesSubscriptionGroups (copies in
  # test/legacy/nzffa) in a separate Ruby, with readers, memberships,
  # groups and subscriptions stubbed. Subscription.find and .active
  # answer their SQL conditions in Ruby.
  def old_results
    script = <<~'RUBY'
      require "json"
      require "date"
      require "stringio"
      require "active_support"
      require "active_support/core_ext"
      old, settings, branches, actions, readers = ARGV[0], JSON.parse(ARGV[1]), JSON.parse(ARGV[2]), JSON.parse(ARGV[3]), JSON.parse(ARGV[4])
      module ActiveRecord; class Base
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
      end; end
      class NzffaSettings; end
      settings.each { |k, v| NzffaSettings.define_singleton_method("#{k}_group_id") { v } }
      module Admin; end
      class AdminController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        attr_reader :out
        def render(text:, **) = (@out = StringIO.new).tap { text.call(nil, @out) }
      end
      G = Struct.new(:id) do
        def readers = GroupReaders.new(id)
      end
      GroupReaders = Struct.new(:id) do
        def clear = Reader::ALL.each { |r| r.ids.delete(id) }
        def <<(rs) = rs.each { |r| r.ids << id }
      end
      class Group
        def self.find(id) = G.new(id)
        def self.branches = BRANCHES.map { G.new(_1) }
        def self.action_groups = ACTIONS.map { G.new(_1) }
        def self.fft_marketplace_group = G.new(NzffaSettings.fft_marketplace_group_id)
        def self.full_membership_group = G.new(NzffaSettings.full_membership_group_id)
      end
      Group::BRANCHES, Group::ACTIONS = branches, actions
      Membership = Struct.new(:reader, :group_id) do
        def destroy = reader.ids.delete(group_id)
      end
      Memberships = Struct.new(:reader) do
        def find_all_by_group_id(ids) = Array(ids).select { reader.ids.include?(_1) }.map { Membership.new(reader, _1) }
        def create(group_id:) = reader.ids << group_id
      end
      Groups = Struct.new(:reader) do
        def <<(g) = reader.ids << g.id
      end
      Sub = Struct.new(:id, :reader_id, :begins_on, :expires_on, :paid, :cancelled, :group_ids, :delivery) do
        def active? = begins_on <= Date.today && expires_on >= Date.today && !cancelled && paid
        def belongs_to_fft = group_ids.include?(NzffaSettings.fft_marketplace_group_id)
        def receive_tree_grower_magazine? = !delivery.nil?
        def tree_grower_delivery_location = delivery
        def groups = group_ids.map { G.new(_1) }
      end
      class Subscription
        def self.find(_, conditions:)
          _sql, after, before = conditions
          ALL.select { |s| s.expires_on.to_time > after && s.expires_on.to_time < before }
        end
        def self.active = ALL.select(&:active?)
      end
      Subscription::ALL = []
      class Reader
        attr_accessor :id, :ids
        def group_ids = ids
        def memberships = Memberships.new(self)
        def groups = Groups.new(self)
        def is_resigned? = ids.include?(NzffaSettings.resigned_members_group_id)
        def subs = Subscription::ALL.select { _1.reader_id == id }
        def subscriptions = Struct.new(:list) { def active_anytime = list.select { !_1.cancelled && _1.paid } }.new(subs)
        def active_subscription = subs.select(&:active?).max_by(&:id)
        def has_active_subscription? = !active_subscription.nil?
        def self.find_each(&) = ALL.each(&)
        def self.find(_, conditions:) = ALL.select { conditions[:id].include?(_1.id) }
      end
      Reader::ALL = readers.map do |id, ids, subs|
        subs.each { |sid, b, e, paid, cancelled, groups, delivery| Subscription::ALL << Sub.new(sid, id, Date.parse(b), Date.parse(e), paid, cancelled, groups, delivery) }
        Reader.new.tap { |r| r.id, r.ids = id, ids.dup }
      end
      load File.join(old, "applies_subscription_groups.rb")
      load File.join(old, "admin_subscriptions_controller.rb")
      c = Admin::SubscriptionsController.new
      c.reapply_subscription_groups
      puts JSON.generate("groups" => Reader::ALL.to_h { [_1.id, _1.ids.uniq] }, "log" => c.out.string)
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, JSON.generate(SETTINGS), JSON.generate(BRANCHES),
                                      JSON.generate(ACTION_GROUPS), JSON.generate(READERS))
    assert status.success?, err
    JSON.parse(out)
  end

  TIERS = { "new_zealand" => 80, "australia" => 81, "everywhere_else" => 82 }.freeze

  def members
    READERS.map do |id, ids, subs|
      subscriptions = subs.map do |sid, b, e, paid, cancelled|
        Reports::Subscription.new(id: sid, begins_on: d(b), expires_on: d(e), paid_on: paid ? d(b) : nil, cancelled_on: cancelled ? d(e) : nil)
      end
      active = subs.zip(subscriptions).select { |_, s| s.active?(on: Date.today) }.max_by { |_, s| s.id }
      Member.new(reader: Subscriber.new(id:, group_ids: ids), subscriptions:,
                 active_subscription: active && Members::ActiveSubscription.new(group_ids: active[0][5] + [TIERS[active[0][6]]].compact))
    end
  end

  def reapply(settings = ORG) = ReapplyGroups.new(organisation: Organisation.from_settings(settings), groups: TREE, magazine_group_ids: [80, 81, 82])

  # The log's lines as [what, sorted ids, reader], since the old code
  # added groups in its own order.
  def lines(log) = log.lines.map(&:chomp).map { |l| l.match(/\A(Removed|Added) \[(.*)\] (?:from|to) reader_id: (\d+)\z/)&.then { [_1[1], _1[2].split(", ").map(&:to_i).sort, _1[3].to_i] } || l }

  # Readers 47 and 48 differ, as Dean decided: the old code took an active
  # marketplace member out of the marketplace newsletter (230), and put a
  # lapsed one in it. Both still leave the non-members group (NZFFA's
  # small-scale forest grower newsletter, 255) when they join.
  DIFFERENT = [47, 48].freeze

  def test_the_same_groups_and_log_as_nzffas_button
    old = old_results
    new = reapply.call(members, on: Date.today)
    READERS.each do |id, *|
      next if DIFFERENT.include?(id)
      assert_equal old["groups"][id.to_s].sort, new.group_ids[id].sort, "reader #{id}"
    end
    assert_equal lines(old["log"]).reject { _1.is_a?(Array) && DIFFERENT.include?(_1[2]) },
                 lines(new.log).reject { _1.is_a?(Array) && DIFFERENT.include?(_1[2]) }
    assert_equal [42, 44, 49], new.non_renewed_reader_ids, "not 1 January (43), not resigned (45), not active (50)"
  end

  def test_the_decided_differences
    old, new = old_results["groups"], reapply.call(members, on: Date.today).group_ids
    assert_equal [], [230, 255] & old["47"], "the old code took both newsletters away"
    assert_equal [229, 11, 81, 232, 230].sort, new[47].sort, "the non-members group goes, the FFT newsletter stays"
    assert_includes old["48"], 230, "the old code put a lapsed marketplace member in its newsletter"
    assert_equal [237], new[48], "now treated like any other lapsed member"
  end

  def test_each_step
    r = reapply
    assert_equal [999, 237], r.remove([12, 232, 80, 999, 102], ever_paid: true), "every group below the members group, headings too"
    assert_equal [], r.remove([12, 232], ever_paid: false)
    assert_equal [5, 232, 12, 81], r.apply([237, 5, 238, 239, 255], [12, 81]), "a resigned reader who pays is no longer resigned"
    assert_equal [255, 232], reapply(ORG.merge("membership.non_members_group_id" => nil)).apply([255], []), "without the setting, nothing to leave"
    assert r.resigned?([239])
    refute reapply(ORG.merge("membership.resigned_group_id" => nil)).resigned?([239])
  end

  def test_optional_status_groups
    plain = reapply(ORG.merge("membership.past_members_group_id" => nil, "membership.non_renewed_members_group_id" => nil))
    result = plain.call(members, on: Date.today)
    assert_equal [999], result.group_ids[42], "no past members group to add"
    refute_match(/non-renewed/, result.log)
    assert_empty result.non_renewed_reader_ids
    assert_raises(ArgumentError) { reapply(ORG.merge("membership.members_group_id" => nil)) }
  end

  def test_the_old_button_skipped_resigned_readers_and_removed_255_as_the_non_members_group
    assert_includes File.read(File.join(OLD, "admin_subscriptions_controller.rb")), "next if reader.is_resigned?"
    assert_includes File.read(File.join(OLD, "applies_subscription_groups.rb")),
                    "reader.memberships.find_all_by_group_id(NzffaSettings.small_scale_forest_grower_newsletter_group_id).each(&:destroy)"
    assert_equal [239, 12, 232], reapply.call(members, on: Date.today).group_ids[45], "left alone, apart from the rebuilt non-renewed group"
  end
end
