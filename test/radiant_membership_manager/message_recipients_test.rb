require "test_helper"
require "json"
require "open3"
require "rbconfig"

class MessageRecipientsTest < Minitest::Test
  include MembershipFixtures

  LEGACY = File.expand_path("../legacy", __dir__)
  Subscriber = Reports::Subscriber
  Member = Members::Member
  ORG = { "membership.name" => "NZFFA", "membership.website" => "https://www.nzffa.org.nz",
          "membership.sender_email" => "noreply@nzffa.org.nz", "membership.secretary_group_id" => "219",
          "membership.newsletter_group_id" => "211", "membership.non_renewed_members_group_id" => "238" }.freeze

  Y = Date.today.year
  def self.day(year, md) = "#{year}-#{md}"

  # Readers: id, groups, renewal opt-out, and subscriptions as [id,
  # begins, expires, paid?, cancelled?, subscription groups]. 12 and 13
  # are branches.
  READERS = [
    [41, [12, 211], nil, [[1, day(Y, "01-01"), day(Y, "12-31"), true, false, [12]]]],
    [42, [12], true, [[2, day(Y, "01-01"), day(Y, "12-31"), true, false, [12]]]],
    [43, [13, 211], false, [[3, day(Y - 1, "01-01"), day(Y - 1, "12-31"), true, false, [13]]]],
    [44, [238], nil, [[4, day(Y - 1, "01-01"), day(Y - 1, "12-31"), true, false, [13]],
                      [5, day(Y - 2, "01-01"), day(Y - 2, "12-31"), true, false, [12]]]],
    [45, [238, 13], nil, [[6, day(Y - 1, "01-01"), day(Y - 1, "12-31"), true, false, [99]]]],
    [46, [12], nil, [[7, day(Y, "01-01"), day(Y, "12-31"), true, false, [12]],
                     [8, day(Y + 1, "01-01"), day(Y + 1, "12-31"), true, false, [12]]]],
    [47, [12], nil, [[9, day(Y + 1, "01-01"), day(Y + 1, "12-31"), false, false, [12]],
                     [10, day(Y, "01-01"), day(Y, "12-31"), true, true, [12]]]],
    [48, [13, 211], nil, [[11, day(Y + 1, "02-01"), day(Y + 2, "01-31"), true, false, [13]]]],
    [49, [211], nil, []],
    [50, [238, 12], nil, [[12, day(Y - 1, "01-01"), day(Y - 1, "12-31"), true, false, [13]]]],
    [51, [12], nil, [[13, day(Y + 1, "01-01"), day(Y + 1, "06-30"), true, false, [12]]]]
  ].freeze

  # Runs the reader extension's message controller with NZFFA's extension
  # (copies in test/legacy) in a separate Ruby. Reader.in_groups,
  # also_in_group, with_membership and has_subscription_for_next_year?
  # answer their SQL conditions in Ruby.
  def old_recipients(option, group_ids)
    script = <<~'RUBY'
      require "json"
      require "date"
      legacy, option, group_ids, readers = ARGV[0], ARGV[1], JSON.parse(ARGV[2]), JSON.parse(ARGV[3])
      class Module
        def alias_method_chain(target, feature)
          alias_method :"#{target}_without_#{feature}", target
          alias_method target, :"#{target}_with_#{feature}"
        end
      end
      module Admin; class ResourceController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
      end; end
      class NzffaSettings; def self.non_renewed_members_group_id = 238; end
      G = Struct.new(:id) do
        def readers = Reader::ALL.select { _1.group_ids.include?(id) }
      end
      class Group
        def self.find(ids) = ids.is_a?(Array) ? ids.map { G.new(_1.to_i) } : G.new(ids.to_i)
      end
      Sub = Struct.new(:id, :begins_on, :expires_on, :paid, :cancelled, :group_ids) do
        def active? = begins_on <= Date.today && expires_on >= Date.today && !cancelled && paid
      end
      class Rel < Array
        def also_in_group(g) = Rel.new(select { _1.group_ids.include?(g.id) })
        def with_membership = Rel.new(select { |r| r.subscriptions.any?(&:active?) })
      end
      class Reader
        attr_accessor :id, :group_ids, :disallow_renewal_mails, :subscriptions
        def self.in_groups(groups) = Rel.new(ALL.select { |r| (r.group_ids & groups.map(&:id)).any? })
        # Subscription.next_year_subscription_for's conditions.
        def has_subscription_for_next_year?
          first, last = Date.new(Date.today.year + 1, 1, 1), Date.new(Date.today.year + 1, 12, 31)
          subscriptions.any? { |s| s.begins_on >= first && s.expires_on >= last && !s.cancelled && s.paid }
        end
      end
      Reader::ALL = readers.map do |id, ids, optout, subs|
        Reader.new.tap do |r|
          r.id, r.group_ids, r.disallow_renewal_mails = id, ids, optout
          r.subscriptions = subs.map { |sid, b, e, paid, cancelled, g| Sub.new(sid, Date.parse(b), Date.parse(e), paid, cancelled, g) }
        end
      end
      load File.join(legacy, "reader/admin_messages_controller.rb")
      module Nzffa; end
      load File.join(legacy, "nzffa/messages_controller_extension.rb")
      Message = Struct.new(:sent) do
        def deliver(readers) = (self.sent = readers.map(&:id)) && []
        def update_attribute(*) = nil
        def reader_message_deliveries = Struct.new(:x) { def create(*) = nil }.new
      end
      class Admin::MessagesController
        include Nzffa::MessagesControllerExtension
        attr_reader :message
        def initialize(params) = (@params, @message = params, Message.new)
        def params = @params
        def flash = {}
        def t(*) = ""
        def redirect_to(*) = nil
        def admin_message_url(*) = nil
      end
      c = Admin::MessagesController.new({ "delivery" => option, :group_ids => group_ids.map(&:to_s) })
      c.deliver
      puts JSON.generate(c.message.sent)
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, LEGACY, option, JSON.generate(group_ids), JSON.generate(READERS))
    assert status.success?, err
    JSON.parse(out)
  end

  def members
    READERS.map do |id, ids, optout, subs|
      Member.new(reader: Subscriber.new(id:, group_ids: ids, disallow_renewal_mails: optout),
                 subscriptions: subs.map do |sid, b, e, paid, cancelled, g|
                   Reports::Subscription.new(id: sid, begins_on: d(b), expires_on: d(e), paid_on: paid ? d(b) : nil,
                                             cancelled_on: cancelled ? d(e) : nil, group_ids: g)
                 end)
    end
  end

  def recipients(settings = ORG) = MessageRecipients.new(organisation: Organisation.from_settings(settings))

  def test_every_option_matches_the_old_message_page
    seen = []
    MessageRecipients::OPTIONS.product([[12], [13], [12, 13], [], [99]]).each do |option, groups|
      old = old_recipients(option, groups)
      new = recipients.call(option, members, groups).map(&:id)
      assert_equal old, new, "#{option} to #{groups}"
      seen << new
    end
    assert_equal({ "newsletter_and_selected_groups" => [41], "selected_groups_current_members_only" => [41, 42, 46],
                   "selected_groups_including_non_renewed" => [41, 42, 46, 44],
                   "selected_groups_wo_disallowed_renewal_mails" => [41, 47, 50, 51] },
                 MessageRecipients::OPTIONS.zip(seen.each_slice(5).map(&:first)).to_h,
                 "for branch 12: 43 isn't current, 44 non-renewed by its latest subscription (by id, not date), 46 paid for next year (51's next year ends in June), 42 opted out")
  end

  def test_the_newsletter_group_comes_from_settings
    assert_equal [43, 48], recipients.call("newsletter_and_selected_groups", members, [13]).map(&:id)
    assert_equal [45], recipients(ORG.merge("membership.newsletter_group_id" => "238"))
                             .call("newsletter_and_selected_groups", members, [13]).map(&:id)
    assert_includes File.read(File.join(LEGACY, "reader/admin_messages_controller.rb")), "newsletter_group = Group.find(211)"
  end

  def test_options_need_their_groups
    assert_equal MessageRecipients::OPTIONS, recipients.options
    assert_equal %w[selected_groups_current_members_only selected_groups_wo_disallowed_renewal_mails],
                 recipients(ORG.merge("membership.newsletter_group_id" => nil, "membership.non_renewed_members_group_id" => nil)).options
    assert_raises(ArgumentError) { recipients(ORG.merge("membership.newsletter_group_id" => nil)).call("newsletter_and_selected_groups", members, [12]) }
    assert_raises(ArgumentError) { recipients.call("all", members, [12]) }
  end

  def test_a_non_renewed_reader_without_subscriptions
    lone = Member.new(reader: Subscriber.new(id: 60, group_ids: [238]))
    assert_equal [41, 42, 46, 44], recipients.call("selected_groups_including_non_renewed", members + [lone], [12]).map(&:id),
                 "left out, where the old code failed"
  end

  def test_the_wording_is_the_old_wording
    I18n.backend = I18n::Backend::Simple.new
    I18n.load_path = RadiantMembershipManager::LOCALE_FILES
    I18n.available_locales = [:en]
    assert_equal "Selected groups who are subscribed to newsletter", I18n.t("radiant_membership_manager.messages.newsletter_and_selected_groups", locale: :en)
    assert_equal "Selected groups including non-renewed members", I18n.t("radiant_membership_manager.messages.selected_groups_including_non_renewed", locale: :en)
  end
end
