require "test_helper"
require "json"
require "open3"
require "rbconfig"

class PastMembersTest < Minitest::Test
  include MembershipFixtures

  OLD = File.expand_path("../legacy/nzffa", __dir__)
  Subscriber = Reports::Subscriber
  Member = Members::Member

  # NZFFA's 36 member-only groups, as the old report had them in its code.
  OLD_IDS = [11, 12, 13, 15, 16, 17, 18, 19, 20, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 35, 36, 37, 38, 39, 80, 201,
             209, 211, 217, 221, 225, 229, 230, 232].freeze

  ORG = { "membership.own_member_numbers?" => "true", "membership.member_id_label" => "Membership ID",
          "membership.name" => "New Zealand Farm Forestry Association Inc.", "membership.short_name" => "NZFFA",
          "membership.website" => "https://www.nzffa.org.nz", "membership.sender_email" => "noreply@nzffa.org.nz",
          "membership.secretary_group_id" => "219", "membership.members_group_id" => "232" }.freeze

  # The same groups arranged below NZFFA's members group (232, its old
  # "full membership" group), at three depths: Branches (101) holds the
  # branch groups, which are grandchildren of the members group; Action
  # groups (102) holds two; the rest are its children.
  TREE = Groups.new(
    [{ id: 232, name: "Members" }, { id: 101, name: "Branches", ancestry: "232", position: 1 },
     { id: 102, name: "Action groups", ancestry: "232", position: 2 },
     *(OLD_IDS.select { _1 < 40 }.map { { id: _1, name: "Branch #{_1}", ancestry: "232/101", position: _1 } }),
     { id: 201, name: "Action 201", ancestry: "232/102" }, { id: 217, name: "Action 217", ancestry: "232/102" },
     *([80, 209, 211, 221, 225, 229, 230].map { { id: _1, name: "Group #{_1}", ancestry: "232", position: 3 } }),
     { id: 237, name: "Past members" }, { id: 240, name: "Postal mail" }].map { Groups::Group.new(**_1) }
  )

  # Readers, in name order: id, member number, forename, surname, email,
  # group ids, active subscription?, subscriptions as [id, expires on,
  # cancelled?, paid?].
  READERS = [
    [41, "4001", "Aroha", "Ngata", "aroha@example.org", [237, 229, 999, 12], false, [[7, "2024-12-31", false, true], [9, "2025-12-31", false, true]]],
    [42, "4002", "Bea", "Smith", "bea@example.org", [12], true, [[10, "2026-12-31", false, true]]],
    [43, "4003", "Cam", "  O'Neil ", nil, [217, 80], false, [[12, "2023-06-30", true, false], [11, "2025-06-30", false, true]]],
    [44, nil, "Dee", "", "dee@example.org", [232], false, []],
    [45, "4005", "Eli", "Lee", "eli@example.org", [237, 240], false, [[13, "2025-12-31", false, true]]],
    [46, "4006", "Fay", "van  der  Berg", "fay@example.org", [211, 230], false, [[14, "2025-03-31", false, false]]]
  ].freeze

  # Runs the old action with NZFFA's own ReaderMixin (for name and
  # active_subscription) on stubbed ActiveRecord: Reader.all gives the
  # readers above, Subscription.active_subscription_for the active ones,
  # and Subscription.last_subscription_for the one with the highest id,
  # as its query ordered them.
  def old_report
    script = <<~'RUBY'
      require "json"
      require "csv"
      require "date"
      require "active_support"
      require "active_support/core_ext/object/blank"
      module ActiveRecord; class Base
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
      end; end
      class NzffaSettings
        def self.method_missing(*) = 0
        def self.respond_to_missing?(*) = true
      end
      module Admin; end
      class AdminController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        def headers = (@headers ||= {})
        def render(text:) = @text = text
        attr_reader :text
      end
      Sub = Struct.new(:id, :expires_on)
      class Subscription
        def self.active_subscription_for(reader) = ACTIVE.include?(reader.id) ? Sub.new(0, nil) : nil
        def self.last_subscription_for(reader) = (SUBS[reader.id] || []).max_by(&:id)
      end
      class Reader
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        def self.all = ALL
        attr_accessor :id, :nzffa_membership_id, :forename, :surname, :email, :group_ids
      end
      load File.join(ARGV[0], "reader_mixin.rb")
      Reader.include(ReaderMixin)
      Subscription::ACTIVE = []
      Subscription::SUBS = {}
      Reader::ALL = JSON.parse(ARGV[1]).map do |id, num, fore, sur, email, groups, active, subs|
        Subscription::ACTIVE << id if active
        Subscription::SUBS[id] = subs.map { |sid, expires, _, _| Sub.new(sid, Date.parse(expires)) }
        Reader.new.tap { |r| r.id, r.nzffa_membership_id, r.forename, r.surname, r.email, r.group_ids = id, num, fore, sur, email, groups }
      end
      load File.join(ARGV[0], "admin_reports_controller.rb")
      c = Admin::ReportsController.new
      c.past_members_no_subscription
      puts JSON.generate("csv" => c.text, "disposition" => c.headers["Content-Disposition"])
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, JSON.generate(READERS))
    assert status.success?, err
    JSON.parse(out)
  end

  def members
    READERS.map do |id, num, fore, sur, email, groups, active, subs|
      Member.new(reader: Subscriber.new(id:, membership_id: num, forename: fore, surname: sur, email:, group_ids: groups),
                 active_subscription: active ? Members::ActiveSubscription.new : nil,
                 subscriptions: subs.map { |sid, expires, cancelled, paid|
                   Reports::Subscription.new(id: sid, begins_on: d(expires).prev_year, expires_on: d(expires),
                                             cancelled_on: cancelled ? d(expires) : nil, paid_on: paid ? d(expires).prev_year : nil)
                 })
    end
  end

  def report(settings = ORG, tree: TREE) = PastMembers.new(organisation: Organisation.from_settings(settings), groups: tree)

  def test_the_same_report_as_nzffas
    old = CSV.parse(old_report["csv"])
    new = CSV.parse(report.csv(members))
    assert_equal old.first.map { _1 == "nzffa_membership_id" ? "membership_id" : _1 }, new.first, "only the member number's heading is renamed"
    assert_equal old.drop(1), new.drop(1)
    assert_equal %w[41 43 44 46], new.drop(1).map(&:first)
    assert_equal ["2025-12-31", "229 12"], new[1].values_at(4, 5), "the last subscription by id; member-only groups in the reader's order"
    assert_equal ["Cam O'Neil ", "2023-06-30"], new[2].values_at(2, 4), "spaces squeezed; the highest id, though cancelled"
    assert_equal [nil, nil], new[3].values_at(2, 4), "no surname, no subscription"
  end

  def test_the_members_group_every_group_below_it_and_no_other
    assert_equal OLD_IDS.sort, (report.member_only_group_ids - [101, 102]).sort,
                 "the same groups, the members group itself included, plus the two holder groups"
    old = File.read(File.join(OLD, "admin_reports_controller.rb"))
    assert_includes old, "subscription_group_ids = [#{OLD_IDS.join(', ')}]"
    refute_includes report.member_only_group_ids, 237, "past members stays outside"
    holder = members.first.with(reader: Subscriber.new(id: 47, group_ids: [101]))
    assert_equal [[47, nil, nil, nil, "2025-12-31", "101"]], report.rows([holder]).drop(1), "a reader in a holder group is listed too"
  end

  def test_file_name_and_setting
    assert_match(/\Aattachment; filename="nzffa_past_members_no_subscription_\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d"\.csv\z/,
                 old_report["disposition"])
    assert_equal "nzffa_past_members_no_subscription_2026-12-14.csv", report.filename(on: d("2026-12-14"))
    assert_raises(ArgumentError) { report(ORG.merge("membership.members_group_id" => nil)) }
  end
end
