require "test_helper"
require "json"
require "open3"
require "rbconfig"

class MembersTest < Minitest::Test
  include MembershipFixtures

  OLD = File.expand_path("../legacy/nzffa", __dir__)
  Subscriber = Reports::Subscriber
  Member = Members::Member
  Active = Members::ActiveSubscription

  # NZFFA's 12 identifier groups, as the old report hard-coded them: the
  # secretaries' group (219) and the other roles.
  ROLES = "Direct debit = 204\nPast member = 237\nPostal mail = 240\nExecutive = 205\nNational newsletter = 211\n" \
          "Neil Barr Foundation trustee = 226\nNewsletter editor = 214\nCouncillor = 203\nPresident = 216\n" \
          "Research committee = 235\nTreasurer = 220"

  ORG = { "membership.name" => "New Zealand Farm Forestry Association Inc.", "membership.short_name" => "NZFFA",
          "membership.website" => "https://www.nzffa.org.nz", "membership.sender_email" => "noreply@nzffa.org.nz",
          "membership.secretary_group_id" => "219", "membership.roles" => ROLES,
          "membership.features.branches?" => "true", "membership.features.magazine?" => "true",
          "membership.magazine.member_price" => "50", "membership.magazine.member_account_code" => "200",
          "marketplace.member_group_ids" => "229, 900" }.freeze

  # Groups: id => [position, kind]. Branches 11-13 and action groups
  # 301-302, out of id order by position; the FFT marketplace group 229.
  GROUPS = { 11 => [3, "branch"], 12 => [1, "branch"], 13 => [2, "branch"], 301 => [5, "action"], 302 => [4, "action"],
             229 => [9, "fft"] }.freeze

  # The branches as the engine would give them: in their groups' order.
  BRANCHES = GROUPS.select { |_, (_, kind)| %w[branch action].include?(kind) }.sort_by { |_, (pos, _)| pos }.map do |id, (_, kind)|
    Branch.new(key: "g#{id}", name: "Group #{id}", kind: kind == "branch" ? :branch : :action_group, group_id: id)
  end

  # Readers, in name order: id, member number, forename, surname, email,
  # phone, mobile, fax, address lines, city, province, country, postcode,
  # special cases, bank account, renewal opt-out, group ids, and the
  # active subscription as [main branch group, group ids] (nil: none).
  READERS = [
    [31, "3001", "Aroha", "Ngata", "aroha@example.org", "04 555 0101", "021 555 0101", "04 555 0102", "12 Rata St", "Kelburn",
     "Wellington", "Wellington", "New Zealand", "6012", "107 204", "12-3456-7890123-00", true,
     [229, 302, 301, 80, 219, 237, 999], [11, [11, 229, 12]]],
    [32, "3002", "Bea", "Smith, Jr", nil, nil, nil, nil, "PO Box 5, \"Rural\"", nil, "Gore", nil, "New Zealand", "9710",
     nil, nil, false, [301, 203, 211], [13, [13]]],
    [33, "3003", "Cam", "O'Neil", "cam@example.org", nil, nil, nil, "1 Main Rd", nil, "Perth", "WA", "Australia", "6000",
     "900", nil, nil, [12, 302, 81, 204, 80], nil],
    [34, nil, "Dee", "Lee", "dee@example.org", nil, nil, nil, "2 Side St", nil, "Nelson", nil, "New Zealand", "7010",
     "", "", true, [], [nil, []]]
  ].freeze

  # Runs the old action with NZFFA's own ReaderMixin (test/legacy/nzffa) on
  # stubbed ActiveRecord: Reader.all gives the readers above, Group and
  # Subscription answer as their old models did (a subscription's groups
  # and Group.action_groups by group position; branches and
  # belongs_to_fft as Subscription defined them), and NzffaSettings has
  # NZFFA's FFT (229) and Tree Grower (80, 81, 82) groups.
  def old_report(action = "members")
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
        IDS = { fft_marketplace_group_id: 229, tg_magazine_new_zealand_group_id: 80, tgm_australia_group_id: 81,
                tgm_everywhere_else_group_id: 82 }
        def self.method_missing(name, *) = IDS.fetch(name, 0)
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
      DATA = JSON.parse(ARGV[1])
      Group = Struct.new(:id, :position, :kind) do
        def self.find(id) = Group::ALL.fetch(id)
        def self.fft_group = find(NzffaSettings.fft_marketplace_group_id)
        def self.action_groups = ActionGroups
        def is_branch_group? = kind == "branch"
        def is_action_group? = kind == "action"
      end
      Group::ALL = DATA["groups"].to_h { |id, (pos, kind)| [id.to_i, Group.new(id.to_i, pos, kind)] }
      module ActionGroups
        def self.find_all_by_id(ids) = Group::ALL.values.select { |g| g.is_action_group? && ids.include?(g.id) }.sort_by(&:position)
      end
      class Subscription
        attr_reader :main_branch, :groups
        def initialize(main, group_ids)
          @main_branch = main && Group.find(main)
          @groups = group_ids.map { |id| Group.find(id) }.sort_by(&:position)
        end
        def branches = groups.select { |g| g.is_branch_group? }
        def belongs_to_fft = groups.include?(Group.fft_group)
        def self.active_subscription_for(reader) = ACTIVE[reader.id]
      end
      class Reader
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        def self.all = ALL
        def self.find_all_by_disallow_renewal_mails(value) = ALL.select { |r| r.disallow_renewal_mails == value }
        attr_accessor :id, :nzffa_membership_id, :forename, :surname, :email, :phone, :mobile, :fax, :post_line1,
                      :post_line2, :post_city, :post_province, :post_country, :postcode, :special_cases,
                      :bank_account_number, :disallow_renewal_mails, :group_ids
      end
      load File.join(ARGV[0], "reader_mixin.rb")
      Reader.include(ReaderMixin)
      Subscription::ACTIVE = {}
      Reader::ALL = DATA["readers"].map do |row|
        Reader.new.tap do |r|
          *fields, groups, active = row
          r.id, r.nzffa_membership_id, r.forename, r.surname, r.email, r.phone, r.mobile, r.fax, r.post_line1,
            r.post_line2, r.post_city, r.post_province, r.post_country, r.postcode, r.special_cases,
            r.bank_account_number, r.disallow_renewal_mails = fields
          r.group_ids = groups
          Subscription::ACTIVE[r.id] = Subscription.new(*active) if active
        end
      end
      load File.join(ARGV[0], "admin_reports_controller.rb")
      c = Admin::ReportsController.new
      c.send(ARGV[2])
      puts JSON.generate("csv" => c.text, "disposition" => c.headers["Content-Disposition"])
    RUBY
    data = { "groups" => GROUPS, "readers" => READERS }
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, JSON.generate(data), action)
    assert status.success?, err
    JSON.parse(out)
  end

  def members(readers = READERS)
    readers.map do |id, num, fore, sur, email, phone, mobile, fax, l1, l2, city, prov, country, code, special, bank, optout, groups, active|
      reader = Subscriber.new(id:, membership_id: num, forename: fore, surname: sur, email:, phone:, mobile:, fax:,
                              post_line1: l1, post_line2: l2, post_city: city, post_province: prov, post_country: country,
                              postcode: code, special_cases: special, bank_account_number: bank,
                              disallow_renewal_mails: optout, group_ids: groups)
      Member.new(reader:, active_subscription: active && Active.new(main_branch_group_id: active[0], group_ids: active[1]))
    end
  end

  def report(settings = ORG) = Members.new(organisation: Organisation.from_settings(settings), branches: BRANCHES,
                                           magazine_group_ids: [80, 81, 82])

  RENAMED = { "nzffa_membership_id" => "membership_id", "tree_grower_group_ids" => "magazine_group_ids" }.freeze

  def test_the_same_report_as_nzffas
    old = CSV.parse(old_report["csv"], col_sep: "\t")
    new = CSV.parse(report.csv(members))
    assert_equal old.first.map { RENAMED.fetch(_1, _1) }, new.first, "only the member number and magazine headings are renamed"
    assert_equal old.drop(1), new.drop(1)
    by_id = new.drop(1).to_h { [_1[0], _1] }
    assert_equal ["11", "229 12 11", "229 302 301", "219 237", "80", "true"], by_id["31"].values_at(14, 15, 16, 18, 20, 21)
    assert_equal [nil, nil, nil, "204", "81 80"], by_id["33"].values_at(14, 15, 16, 18, 20), "no active subscription"
    assert_equal "203 211", by_id["32"][18], "in the reader's order, not the settings'"
    assert_equal [nil, "", "", ""], by_id["34"].values_at(14, 15, 16, 18), "an active subscription with no groups"
  end

  def test_the_old_identifier_groups_tabs_and_file_name
    old = File.read(File.join(OLD, "reader_mixin.rb"))
    assert_includes old, "(group_ids & [204, 237, 240, 205, 211, 226, 214, 203, 216, 235, 219, 220]).join(' ')"
    assert_equal [204, 237, 240, 205, 211, 226, 214, 203, 216, 235, 219, 220].sort, Organisation.from_settings(ORG).role_group_ids.sort
    assert_includes File.read(File.join(OLD, "admin_reports_controller.rb")), 'CSV.generate(:col_sep => "\t")'
    assert_match(/\Aattachment; filename="nzffa_members_\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d"\.csv\z/, old_report["disposition"])
    assert_equal "nzffa_members_2026-12-14.csv", report.filename(on: d("2026-12-14"))
    assert_includes report.csv(members).lines[2], "\"PO Box 5, \"\"Rural\"\"\"", "commas, quoted"
  end

  def test_any_of_the_marketplace_groups
    m = members([READERS.first.dup.tap { _1[-1] = [11, [11, 900]] }])
    assert_equal [11, "900 11", "900 302 301"], report.rows(m).last.values_at(14, 15, 16)
    no_market = ORG.merge("marketplace.member_group_ids" => nil)
    assert_equal [11, "12 11", "302 301"], report(no_market).rows(members).find { _1[0] == 31 }.values_at(14, 15, 16)
  end

  def test_another_organisations_roles
    o = ORG.merge("membership.secretary_group_id" => "5", "membership.roles" => "Chair = 6\nCommittee = 7")
    m = members([READERS.first.dup.tap { _1[-2] = [7, 9, 5, 219] }])
    assert_equal "7 5", report(o).rows(m).last[18]
  end

  def test_branch_and_magazine_columns_only_when_switched_on
    off = ORG.merge("membership.features.branches?" => "false", "membership.features.magazine?" => "false")
    r = report(off)
    refute_includes r.columns, "main_branch_group_id"
    refute_includes r.columns, "magazine_group_ids"
    assert_equal %w[special_cases identifiers bank_account_number disallow_renewal_mails], r.columns.last(4)
    row = r.rows(members).find { _1[0] == 31 }
    assert_equal ["107 204", "219 237", "12-3456-7890123-00", true], row.last(4)
    assert_equal r.columns.size, row.size
  end

  # The renewal opt-outs report: the members report for readers who opted
  # out of renewal emails, without that column.
  def optouts(settings = ORG) = RenewalOptouts.new(organisation: Organisation.from_settings(settings), branches: BRANCHES,
                                                   magazine_group_ids: [80, 81, 82])

  def test_the_same_renewal_optouts_report_as_nzffas
    old = old_report("members_w_subscription_renewal_optout")
    old_rows = CSV.parse(old["csv"], col_sep: "\t")
    new = CSV.parse(optouts.csv(members))
    assert_equal old_rows.first.map { RENAMED.fetch(_1, _1) }, new.first
    refute_includes new.first, "disallow_renewal_mails"
    assert_equal old_rows.drop(1), new.drop(1)
    assert_equal %w[31 34], new.drop(1).map(&:first), "only those who opted out; not false, not blank"
    assert_match(/\Aattachment; filename="nzffa_members_w_subscription_renewal_optout_\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d"\.csv\z/,
                 old["disposition"])
    assert_equal "nzffa_members_w_subscription_renewal_optout_2026-12-14.csv", optouts.filename(on: d("2026-12-14"))
  end

  def test_renewal_optouts_without_branches_or_the_magazine
    off = ORG.merge("membership.features.branches?" => "false", "membership.features.magazine?" => "false")
    r = optouts(off)
    assert_equal %w[special_cases identifiers bank_account_number], r.columns.last(3)
    rows = r.rows(members)
    assert_equal [r.columns.size], rows.map(&:size).uniq
    assert_equal ["219 237", "12-3456-7890123-00"], rows[1].last(2)
  end
end
