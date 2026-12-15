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

  # The secretaries' group, a member roles group holding NZFFA's officers
  # (Councillors two levels down, under Council), a newsletters group, the
  # members group (NZFFA's 232) holding the branches, action groups,
  # marketplace and magazine groups, and the status groups, as NZFFA would
  # arrange them, with main groups.
  ORG = { "membership.name" => "New Zealand Farm Forestry Association Inc.", "membership.short_name" => "NZFFA",
          "membership.website" => "https://www.nzffa.org.nz", "membership.sender_email" => "noreply@nzffa.org.nz",
          "membership.secretary_group_id" => "219", "membership.roles_group_id" => "500",
          "membership.newsletters_group_id" => "600", "membership.past_members_group_id" => "237",
          "membership.non_renewed_members_group_id" => "238", "membership.members_group_id" => "232",
          "membership.special_cases" => "Life member = 107\nBranch life member = 101\nPaid branch life member = 111\n" \
                                        "Complimentary magazine = 102\nDirect debit = 204\nOlsens = 110\nOptions only = 900",
          "membership.features.main_group?" => "true", "membership.features.magazine?" => "true",
          "membership.magazine.member_price" => "50", "membership.magazine.member_account_code" => "200",
          "marketplace.member_group_ids" => "229, 900" }.freeze

  TREE = Groups.new([
    { id: 500, name: "Member roles" }, { id: 501, name: "Council", ancestry: "500", position: 1 },
    { id: 203, name: "Councillors", ancestry: "500/501" }, { id: 205, name: "Executive", ancestry: "500", position: 2 },
    { id: 216, name: "Presidents", ancestry: "500", position: 3 }, { id: 220, name: "Treasurers", ancestry: "500", position: 4 },
    { id: 214, name: "Newsletter editors", ancestry: "500", position: 5 },
    { id: 235, name: "Research committee", ancestry: "500", position: 6 },
    { id: 226, name: "Neil Barr Foundation trustees", ancestry: "500", position: 7 },
    { id: 600, name: "Newsletters" }, { id: 230, name: "FFT newsletter", ancestry: "600", position: 2 },
    { id: 211, name: "NZFFA members newsletter", ancestry: "600", position: 1 },
    { id: 255, name: "Small-scale forest grower newsletter", ancestry: "600", position: 3 },
    { id: 232, name: "Members" }, { id: 101, name: "Branches", ancestry: "232", position: 1 },
    { id: 102, name: "Action groups", ancestry: "232", position: 2 },
    *{ 12 => 1, 13 => 2, 11 => 3 }.map { |id, pos| { id:, name: "Branch #{id}", ancestry: "232/101", position: pos } },
    *{ 302 => 4, 301 => 5 }.map { |id, pos| { id:, name: "Action group #{id}", ancestry: "232/102", position: pos } },
    { id: 229, name: "Farm Forestry Timbers", ancestry: "232", position: 3 },
    *[80, 81, 82].map { { id: _1, name: "Magazine #{_1}", ancestry: "232", position: 4 } }
  ].map { Groups::Group.new(**_1) })

  # The identifier groups NZFFA's old report had in its code but that now
  # sit outside the member roles group, as Dean decided: direct debit (a
  # special case column now), past members (the status column), postal
  # mail (left out) and the national newsletter (a newsletter column).
  NOT_ROLES = %w[204 237 240 211].freeze

  # The columns added to NZFFA's report.
  ADDED = %w[status life_member branch_life_member paid_branch_life_member complimentary_magazine direct_debit olsens
             options_only nzffa_members_newsletter fft_newsletter small_scale_forest_grower_newsletter].freeze

  # The marketplace group's own column, new: NZFFA's old report put it at
  # the start of both branch columns instead.
  MARKETPLACE_COLUMN = "farm_forestry_timbers_group_ids"

  ON = Date.new(2026, 12, 14)

  # Groups: id => [position, kind]. Branches 11-13 and action groups
  # 301-302, out of id order by position; the FFT marketplace group 229.
  GROUPS = { 11 => [3, "branch"], 12 => [1, "branch"], 13 => [2, "branch"], 301 => [5, "action"], 302 => [4, "action"],
             229 => [9, "fft"] }.freeze

  # Readers, in name order: id, member number, forename, surname, email,
  # phone, mobile, fax, address lines, city, province, country, postcode,
  # special cases, bank account, renewal opt-out, group ids, and the
  # active subscription as [main branch group, group ids] (nil: none). The
  # subscriptions include the action groups their readers are in, which the
  # old report took from the reader.
  READERS = [
    [31, "3001", "Aroha", "Ngata", "aroha@example.org", "04 555 0101", "021 555 0101", "04 555 0102", "12 Rata St", "Kelburn",
     "Wellington", "Wellington", "New Zealand", "6012", "107 204", "12-3456-7890123-00", true,
     [229, 302, 301, 80, 219, 237, 999], [11, [11, 229, 12, 302, 301]]],
    [32, "3002", "Bea", "Smith, Jr", nil, nil, nil, nil, "PO Box 5, \"Rural\"", nil, "Gore", nil, "New Zealand", "9710",
     nil, nil, false, [301, 203, 211], [13, [13, 301]]],
    [33, "3003", "Cam", "O'Neil", "cam@example.org", nil, nil, nil, "1 Main Rd", nil, "Perth", "WA", "Australia", "6000",
     "900 1107", nil, nil, [12, 302, 81, 204, 80], nil],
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

  # Each reader's subscriptions, for their status: 31, 32 and 34 have an
  # active one; 33's expired on 31 December last year.
  SUBSCRIPTIONS = { 31 => [[1, "2026-01-01", "2026-12-31", "2026-01-05"]], 32 => [[2, "2026-03-01", "2027-02-28", "2026-03-01"]],
                    33 => [[3, "2025-01-01", "2025-12-31", "2025-01-10"]], 34 => [[4, "2026-06-01", "2027-05-31", "2026-06-01"]] }.freeze

  def subs(rows) = rows.map { |id, b, e, paid, cancelled| Reports::Subscription.new(id:, begins_on: d(b), expires_on: d(e), paid_on: paid && d(paid), cancelled_on: cancelled && d(cancelled)) }

  def members(readers = READERS)
    readers.map do |id, num, fore, sur, email, phone, mobile, fax, l1, l2, city, prov, country, code, special, bank, optout, groups, active|
      reader = Subscriber.new(id:, membership_id: num, forename: fore, surname: sur, email:, phone:, mobile:, fax:,
                              post_line1: l1, post_line2: l2, post_city: city, post_province: prov, post_country: country,
                              postcode: code, special_cases: special, bank_account_number: bank,
                              disallow_renewal_mails: optout, group_ids: groups)
      Member.new(reader:, active_subscription: active && Active.new(main_group_id: active[0], group_ids: active[1]),
                 subscriptions: subs(SUBSCRIPTIONS.fetch(id, [])))
    end
  end

  def report(settings = ORG, kind: Members) = kind.new(organisation: Organisation.from_settings(settings),
                                                       magazine_group_ids: [80, 81, 82], groups: TREE)

  RENAMED = { "nzffa_membership_id" => "membership_id", "tree_grower_group_ids" => "magazine_group_ids",
              "main_branch_group_id" => "main_group_id", "associated_branch_group_ids_string" => "branches_group_ids",
              "action_group_group_ids_string" => "action_groups_group_ids" }.freeze

  # The new rows without the added columns, and the old rows with the
  # headings renamed, the identifiers that are no longer roles left out,
  # and the marketplace group (now its own column) left out of the branch
  # and action group columns.
  def comparable(old_csv, new_rows)
    keep = new_rows.first.each_index.reject { (ADDED + [MARKETPLACE_COLUMN]).include?(new_rows.first[_1]) }
    old = CSV.parse(old_csv, col_sep: "\t")
    at = old.first.index("identifiers")
    lists = old.first.each_index.select { %w[associated_branch_group_ids_string action_group_group_ids_string].include?(old.first[_1]) }
    old = old.map.with_index do |row, i|
      row = row.dup
      if i.positive?
        row[at] = (row[at].split(" ") - NOT_ROLES).join(" ")
        lists.each { |c| row[c] = (row[c].split(" ") - %w[229]).join(" ") if row[c] }
      end
      i.zero? ? row.map { RENAMED.fetch(_1, _1) } : row
    end
    [old, new_rows.map { _1.values_at(*keep) }]
  end

  def cells(rows, id, *headings) = headings.map { rows.find { |r| r[0] == id.to_s || r[0] == id }[rows.first.index(_1)] }

  def test_the_same_report_as_nzffas
    new = CSV.parse(report.csv(members, on: ON))
    old, kept = comparable(old_report["csv"], new)
    assert_equal old.first, kept.first, "only the added columns and the renamed headings differ"
    assert_equal old.drop(1), kept.drop(1)
    group_columns = ["main_group_id", "branches_group_ids", "action_groups_group_ids", MARKETPLACE_COLUMN]
    assert_equal group_columns, new.first & group_columns, "in the tree's order"
    assert_equal ["11", "12 11", "302 301", "229", "219", "80", "true"],
                 cells(new, 31, *group_columns, "identifiers", "magazine_group_ids", "disallow_renewal_mails")
    assert_equal [nil, nil, nil, nil, "", "81 80"], cells(new, 33, *group_columns, "identifiers", "magazine_group_ids"),
                 "no active subscription; group 204 is no longer an identifier"
    assert_equal [nil, "", "", "", ""], cells(new, 34, *group_columns, "identifiers")
  end

  def test_the_added_columns
    new = CSV.parse(report.csv(members, on: ON))
    assert_equal ADDED, new.first & ADDED
    assert_equal ["member", "107 204", "true", "false", "true", "false"],
                 cells(new, 31, "status", "special_cases", "life_member", "complimentary_magazine", "direct_debit", "options_only")
    assert_equal ["non-renewed member", "900 1107", "true", "false"], cells(new, 33, "status", "special_cases", "options_only", "life_member"),
                 "a whole code: 1107 isn't 107"
    assert_equal ["203", "true", "false", "false"],
                 cells(new, 32, "identifiers", "nzffa_members_newsletter", "fft_newsletter", "small_scale_forest_grower_newsletter"),
                 "a role two levels below the member roles group counts; 211 is a newsletter, not a role"
    assert_equal %w[nzffa_members_newsletter fft_newsletter small_scale_forest_grower_newsletter],
                 new.first.select { _1.end_with?("newsletter") }, "newsletters in their groups' order"
  end

  def test_membership_status
    r = report
    status = ->(subscriptions, active: false, groups: []) {
      r.status(Member.new(reader: Subscriber.new(id: 1, group_ids: groups), active_subscription: active ? Active.new : nil,
                          subscriptions: subs(subscriptions)), on: ON)
    }
    last_year = [[1, "2025-01-02", "2025-12-31", "2025-01-02"]]
    long_ago = [[1, "2020-01-01", "2020-12-31", "2020-01-01"]]
    assert_equal "member", status.([], active: true)
    assert_equal "member", status.([], active: true, groups: [5]), "a member who resigns stays one until it expires"
    assert_equal "non-renewed member", status.(last_year, groups: [238])
    assert_equal "non-renewed member", status.([[1, "2025-01-02", "2025-12-31", nil]], groups: [237]), "any subscription last year, paid or not"
    assert_equal "non-renewed member", status.([[1, "2024-01-01", "2025-01-02", "2024-01-01"]], groups: [237])
    assert_equal "past member", status.([[1, "2024-01-01", "2025-01-01", "2024-01-01"]], groups: [237]), "the button's query left out 1 January"
    assert_equal "past member", status.(long_ago, groups: [237])
    assert_equal "past member", status.(long_ago, groups: [12]), "expired, not yet moved by the button: still in a branch group"
    assert_equal "past member", status.(long_ago, groups: [232]), "or still in the members group itself"
    assert_equal "non-renewed member", status.(last_year, groups: [101]), "a holder group below Subscriptions counts too"
    assert_nil status.(long_ago), "resigned: staff took them out of the status and member-only groups"
    assert_nil status.(last_year, groups: [211, 999]), "a newsletter isn't a member-only group"
    assert_nil status.([[1, "2020-01-01", "2020-12-31", "2020-01-01", "2020-02-01"]], groups: [237]), "cancelled, so never a paid member"
    assert_nil status.([[1, "2020-01-01", "2020-12-31", nil]], groups: [237]), "never paid"
    assert_nil status.([], groups: [237]), "never a member"
  end

  def test_readers_without_a_status_are_left_out
    resigned = READERS.first.dup.tap { _1[0] = 35; _1[-2] = [219, 239]; _1[-1] = nil }
    never = READERS.first.dup.tap { _1[0] = 36; _1[-2] = [211]; _1[-1] = nil }
    rows = report.rows(members(READERS + [resigned, never]), on: ON)
    assert_equal [31, 32, 33, 34], rows.drop(1).map(&:first)
    assert_equal ["member", "member", "non-renewed member", "member"], rows.drop(1).map { _1[rows.first.index("status")] }
  end

  def test_the_old_identifier_groups_tabs_and_file_name
    old = File.read(File.join(OLD, "reader_mixin.rb"))
    assert_includes old, "(group_ids & [204, 237, 240, 205, 211, 226, 214, 203, 216, 235, 219, 220]).join(' ')"
    assert_equal ([204, 237, 240, 205, 211, 226, 214, 203, 216, 235, 219, 220].map(&:to_s) - NOT_ROLES + ["501"]).sort,
                 report.role_group_ids.map(&:to_s).sort, "every group below the member roles group, the Council holder (501) included"
    assert_includes File.read(File.join(OLD, "admin_reports_controller.rb")), 'CSV.generate(:col_sep => "\t")'
    assert_match(/\Aattachment; filename="nzffa_members_\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d"\.csv\z/, old_report["disposition"])
    assert_equal "nzffa_members_2026-12-14.csv", report.filename(on: d("2026-12-14"))
    assert_includes report.csv(members, on: ON).lines[2], "\"PO Box 5, \"\"Rural\"\"\"", "commas, quoted"
  end

  def test_the_subscription_groups_columns_follow_the_tree
    m = members([READERS.first.dup.tap { _1[-1] = [229, [229, 13]] }])
    assert_equal [229, "13", "", "229"], cells(report.rows(m, on: ON), 31, "main_group_id", "branches_group_ids",
                                               "action_groups_group_ids", MARKETPLACE_COLUMN), "the marketplace group can be the main group"
    tree = Groups.new([{ id: 232, name: "Members" }, { id: 7, name: "Regions", ancestry: "232" },
                       { id: 8, name: "North", ancestry: "232/7" }, { id: 9, name: "Marketplace", ancestry: "232" },
                       { id: 229, name: "Farm Forestry Timbers", ancestry: "232/9" }, { id: 900, name: "Specialty Timbers", ancestry: "232/9" }]
                      .map { Groups::Group.new(**_1) })
    r = Members.new(organisation: Organisation.from_settings(ORG.merge("membership.features.main_group?" => "false")), groups: tree)
    rows = r.rows(members([READERS.first.dup.tap { _1[-1] = [nil, [900, 8, 229]] }]), on: ON)
    assert_equal %w[regions_group_ids marketplace_group_ids], rows.first & %w[main_group_id regions_group_ids marketplace_group_ids],
                 "a heading for each group above, no main group column"
    assert_equal ["8", "229 900"], cells(rows, 31, "regions_group_ids", "marketplace_group_ids")
  end

  def test_another_organisations_roles_special_cases_and_newsletters
    o = ORG.merge("membership.secretary_group_id" => "5", "membership.roles_group_id" => "6", "membership.newsletters_group_id" => "8",
                  "membership.special_cases" => "Honorary = H")
    tree = Groups.new([{ id: 6, name: "Officers" }, { id: 7, name: "Chair", ancestry: "6" }, { id: 8, name: "News" },
                       { id: 9, name: "Monthly bulletin", ancestry: "8" }].map { Groups::Group.new(**_1) })
    r = Members.new(organisation: Organisation.from_settings(o), groups: tree)
    m = members([READERS.first.dup.tap { _1[14] = "H"; _1[-2] = [7, 9, 5, 219] }])
    rows = r.rows(m, on: ON)
    assert_equal ["7 5", "true", "true"], cells(rows, 31, "identifiers", "honorary", "monthly_bulletin")
    refute_includes rows.first, "life_member"
  end

  def test_subscription_group_and_magazine_columns_only_when_set
    off = ORG.merge("membership.members_group_id" => nil, "membership.features.main_group?" => "false", "membership.features.magazine?" => "false")
    r = report(off)
    refute_includes r.columns, "main_group_id"
    refute_includes r.columns, "branches_group_ids"
    refute_includes r.columns, "magazine_group_ids"
    rows = r.rows(members, on: ON)
    assert_equal [r.columns.size], rows.map(&:size).uniq
    assert_equal ["member", "219", "12-3456-7890123-00", true], cells(rows, 31, "status", "identifiers", "bank_account_number", "disallow_renewal_mails")
  end

  # The renewal opt-outs report: the members report for readers who opted
  # out of renewal emails, without that column.
  def test_the_same_renewal_optouts_report_as_nzffas
    old = old_report("members_w_subscription_renewal_optout")
    new = CSV.parse(report(kind: RenewalOptouts).csv(members, on: ON))
    old_rows, kept = comparable(old["csv"], new)
    assert_equal old_rows.first, kept.first
    refute_includes new.first, "disallow_renewal_mails"
    assert_equal old_rows.drop(1), kept.drop(1)
    assert_equal %w[31 34], new.drop(1).map(&:first), "only those who opted out; not false, not blank"
    assert_match(/\Aattachment; filename="nzffa_members_w_subscription_renewal_optout_\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d"\.csv\z/,
                 old["disposition"])
    assert_equal "nzffa_members_w_subscription_renewal_optout_2026-12-14.csv", report(kind: RenewalOptouts).filename(on: d("2026-12-14"))
  end

  def test_renewal_optouts_without_subscription_groups_or_the_magazine
    off = ORG.merge("membership.members_group_id" => nil, "membership.features.main_group?" => "false", "membership.features.magazine?" => "false")
    r = report(off, kind: RenewalOptouts)
    assert_equal %w[nzffa_members_newsletter fft_newsletter small_scale_forest_grower_newsletter], r.columns.last(3)
    rows = r.rows(members, on: ON)
    assert_equal [r.columns.size], rows.map(&:size).uniq
    assert_equal ["219", "12-3456-7890123-00"], cells(rows, 31, "identifiers", "bank_account_number")
  end
end
