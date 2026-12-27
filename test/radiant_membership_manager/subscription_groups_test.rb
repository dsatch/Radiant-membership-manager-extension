require "test_helper"
require "json"
require "open3"
require "rbconfig"

class SubscriptionGroupsTest < Minitest::Test
  include MembershipFixtures

  OLD = File.expand_path("../legacy/nzffa", __dir__)

  # Made-up branches and action groups, as NZFFA's reader groups were
  # (kind is how the old code told them apart).
  GROUPS = [
    { id: 21, name: "Waikato", kind: :branch, annual_levy: 20, account_codes: "4-2100,2-3400,4-1100" },
    { id: 22, name: "Auckland", kind: :branch, annual_levy: 25, account_codes: "4-2110,2-3410,4-1110" },
    { id: 23, name: "Otago", kind: :branch, annual_levy: 15, account_codes: "4-2120,2-3420,4-1120" },
    { id: 31, name: "Eucalypt", kind: :action_group, annual_levy: 30, account_codes: "4-2500,2-3500,4-1050" },
    { id: 32, name: "Heritage", kind: :action_group, annual_levy: 10, account_codes: "4-2510,2-3510" }
  ].freeze
  # The same groups as NZFFA would arrange them below its members group,
  # with its marketplace group directly below it and a magazine group,
  # which the magazine prices.
  TREE = Groups.new([
    { id: 1, name: "Members" }, { id: 2, name: "Branches", ancestry: "1", position: 1 },
    { id: 3, name: "Action groups", ancestry: "1", position: 2 },
    { id: 21, name: "Waikato", ancestry: "1/2", position: 1 }, { id: 22, name: "Auckland", ancestry: "1/2", position: 2 },
    { id: 23, name: "Otago", ancestry: "1/2", position: 3 },
    { id: 31, name: "Eucalypt", ancestry: "1/3" }, { id: 32, name: "Heritage", ancestry: "1/3" },
    { id: 229, name: "Farm Forestry Timbers", ancestry: "1", position: 3 }, { id: 80, name: "NZ magazine", ancestry: "1", position: 4 }
  ].map { Groups::Group.new(**_1) })
  MARKETPLACE = { id: 229, annual_levy: 40, account_codes: "4-1500,2-3360,4-1010" }.freeze

  SIZES = { "0 - 10" => 0, "11 - 40" => 51, "41+" => 120 }.freeze
  ADMIN_LEVY = 19

  CASES = [
    # main, branches, action groups, forest size, life, branch life, paid branch life, advance, term
    ["Waikato", ["Waikato"], [], "11 - 40", false, false, false, false, ["2027-01-01", "2027-12-31"]],
    ["Waikato", ["Waikato", "Auckland"], ["Eucalypt"], "41+", false, false, false, true, ["2027-01-01", "2027-12-31"]],
    ["Auckland", ["Auckland", "Otago"], [], "0 - 10", true, false, false, false, ["2026-03-01", "2026-12-31"]],
    ["Otago", ["Otago"], ["Eucalypt", "Heritage"], "11 - 40", false, true, false, false, ["2027-01-01", "2027-12-31"]],
    ["Waikato", ["Waikato", "Otago"], ["Heritage"], "41+", false, false, true, false, ["2026-06-20", "2026-12-31"]],
    ["Eucalypt", [], ["Eucalypt"], "11 - 40", false, false, false, true, ["2026-11-20", "2027-12-31"]],
    ["Heritage", ["Otago"], ["Heritage", "Eucalypt"], "0 - 10", true, false, false, false, ["2027-01-01", "2027-12-31"]]
  ].freeze

  # Runs NZFFA's last CreateOrder and add_order_lines_to_invoice (copies in
  # test/legacy/nzffa) in a separate Ruby, with ActiveRecord, settings,
  # groups, readers and the Xero invoice stubbed.
  def old_results
    script = <<~'RUBY'
      require "json"
      require "date"
      require "active_support"
      require "active_support/core_ext"
      old, groups, sizes, admin, cases = ARGV[0], JSON.parse(ARGV[1]), JSON.parse(ARGV[2]), ARGV[3].to_i, JSON.parse(ARGV[4])
      module ActiveRecord; class Base
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
      end; end
      NzffaSettings = Struct.new(:admin_levy, :forest_size_levys, :fft_marketplace_levy).new(admin, sizes, 0)
      Grp = Struct.new(:id, :name, :kind, :annual_levy, :account_codes) do
        def is_branch_group? = kind == "branch"
      end
      GROUPS = groups.map { |g| Grp.new(g["id"], g["name"], g["kind"], g["annual_levy"], g["account_codes"]) }
      class Group
        def self.find_by_name(name) = GROUPS.find { |g| g.name == name }
        def self.tgm_groups = []
      end
      load File.join(old, "calculates_subscription_levy.rb")
      load File.join(old, "order.rb")
      load File.join(old, "create_order.rb")
      OrderLine = Struct.new(:kind, :particular, :amount, :is_refundable, keyword_init: true)
      class Order
        attr_accessor :subscription, :amount, :advance
        def order_lines = (@lines ||= [])
        def add_charge(**line) = order_lines << OrderLine.new(**line)
        def advance_payment? = advance
      end
      Reader = Struct.new(:life, :branch_life, :paid_branch_life) do
        def is_life_member? = life
        def is_branch_life_member? = branch_life
        def is_paid_branch_life_member? = paid_branch_life
        def is_complimentary_tree_grower? = false
      end
      Subscription = Struct.new(:main_branch, :branches, :action_groups, :ha_of_planted_trees, :reader, :begins_on, :expires_on) do
        def main_branch_name = main_branch&.name
        def receive_tree_grower_magazine? = false
        def belongs_to_fft = false
        def contribute_to_research_fund? = false
        def length_in_years = CalculatesSubscriptionLevy.subscription_length(begins_on, expires_on)
      end
      class Invoice
        def lines = (@lines ||= [])
        def add_line_item(**line)
          line[:tracking] = []
          lines << line
          Object.new.tap { |li| li.define_singleton_method(:add_tracking) { |name:, option:| line[:tracking] << [name, option] } }
        end
      end
      find = ->(name) { GROUPS.find { |g| g.name == name } }
      out = cases.map do |main, branches, groups, size, life, branch_life, paid, advance, (begins, expires)|
        sub = Subscription.new(find.(main), branches.map(&find), groups.map(&find), size,
                               Reader.new(life, branch_life, paid), Date.parse(begins), Date.parse(expires))
        order = CreateOrder.from_subscription(sub)
        order.advance = advance
        invoice = Invoice.new
        order.add_order_lines_to_invoice(invoice)
        { "charges" => order.order_lines.map { |l| [l.kind, l.particular.to_s, format("%.2f", l.amount)] }.sort,
          "invoice" => invoice.lines.map { |l| [l[:description], l[:account_code], format("%.2f", l[:unit_amount]), l[:tracking]] }.sort }
      end
      puts JSON.generate(out)
    RUBY
    args = [OLD, JSON.generate(GROUPS), JSON.generate(SIZES), ADMIN_LEVY.to_s, JSON.generate(CASES)]
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, *args)
    assert status.success?, err
    JSON.parse(out)
  end

  def records = Legacy::NzffaSubscriptionGroups.records(GROUPS + [MARKETPLACE])
  def groups(main_group: true, records: self.records) = SubscriptionGroups.new(records, tree: TREE, members_group_id: 1, main_group:,
                                                                                 tracking_category: "Branch", excluded_group_ids: [80])
  def id(name) = GROUPS.find { _1[:name] == name }[:id]

  # NZFFA's forest sizes as levels, as an organisation would set them up.
  def levels(main_group: true)
    sizes = SIZES.each_with_index.map do |(size, price), i|
      Level.new(key: %w[small medium large][i], name: "Area levy #{size}", annual_price: price, position: i,
                current_account_code: %w[4-1400 4-1402 4-1403][i], advance_account_code: "2-3350", waived_for_life_members: true)
    end
    admin = Level.new(key: "admin", name: "Admin levy", annual_price: ADMIN_LEVY, kind: :add_on, required: true,
                      waived_for_life_members: true, current_account_code: "4-1000")
    Levels.new(sizes + [admin], multiple_levels: true, subscription_groups: groups(main_group:))
  end

  def new_results
    calc = levels.calculator
    CASES.map do |main, chosen, action, size, life, branch_life, paid, advance, (begins, expires)|
      draft = calc.quote(term: Term.new(begins_on: d(begins), expires_on: d(expires)), level: %w[small medium large][SIZES.keys.index(size)],
                         base_subscription_free: life || branch_life, main_group_levy_waived: paid || life || branch_life,
                         main_group: id(main), groups: (chosen + action).map { id(_1) })
      { "amounts" => draft.lines.map { |l| [l.description, format("%.2f", l.amount)] }.sort,
        "invoice" => draft.lines.map { |l| [l.description, l.account_code(advance:), format("%.2f", l.amount), l.tracking.map(&:to_a)] }.sort }
    end
  end

  # The old invoice, with the changes Dean decided: lines named from the
  # tree ("Branches: Waikato" for "Branch levy - Waikato"), one tracking
  # category ("Branch", as NZFFA would set it) instead of "Sub Group" for
  # action groups, and the main group's levy free for life members
  # whatever the group, where the old code charged a main action group's.
  def as_decided(old, kase)
    main, _, _, _, life, branch_life, paid = kase
    main_action = GROUPS.find { _1[:name] == main }[:kind] == :action_group
    old["invoice"].map do |description, account, amount, tracking|
      description = description.sub(/\ABranch levy - /, "Branches: ").sub(/\AAction group levy - /, "Action groups: ")
      amount = "0.00" if main_action && (life || branch_life || paid) && description == "Action groups: #{main}"
      [description, account, amount, tracking.map { |category, option| [category == "Sub Group" ? "Branch" : category, option] }]
    end.sort
  end

  def test_charges_and_invoices_as_nzffa_did
    old_results.zip(new_results, CASES).each do |old, new, kase|
      assert_equal as_decided(old, kase), new["invoice"], "invoice lines #{kase.first(4)}"
    end
    last = old_results.last
    assert_includes last["invoice"].map { _1.values_at(0, 2) }, ["Action group levy - Heritage", "10.00"],
                    "the old code charged a life member's main action group"
    assert_includes new_results.last["invoice"].map { _1.values_at(0, 2) }, ["Action groups: Heritage", "0.00"]
  end

  def test_the_admin_levy_goes_to_the_main_group
    draft = levels.calculator.quote(term: Term.year(2027), level: "medium", main_group: 22)
    admin = draft.lines.find { |l| l.key == "admin" }
    assert_equal({ current: "4-1110", advance: "2-3410" }, admin.account_codes)
    assert_equal [["Branch", "Auckland"]], admin.tracking
    market = levels.calculator.quote(term: Term.year(2027), level: "medium", main_group: 229).lines.find { |l| l.key == "admin" }
    assert_equal({ current: "4-1010", advance: "2-3360" }, market.account_codes, "the marketplace group can be the main group")
  end

  def test_without_a_main_group_the_admin_levy_keeps_its_own_accounts
    draft = levels.calculator.quote(term: Term.year(2027), level: "medium")
    admin = draft.lines.find { |l| l.key == "admin" }
    assert_equal({ current: "4-1000" }, admin.account_codes)
    assert_empty admin.tracking
  end

  def levies(draft) = draft.lines.select { _1.key.start_with?("group-") }.to_h { [_1.description, _1.amount] }

  def test_the_main_group_first_then_the_tree_order
    draft = levels.calculator.quote(term: Term.year(2027), level: "small", main_group: 23, groups: [229, 32, 21, 23])
    assert_equal ["Branches: Otago", "Branches: Waikato", "Action groups: Heritage", "Farm Forestry Timbers"], levies(draft).keys
  end

  def test_only_the_main_groups_levy_is_free_whatever_the_group
    calc = levels.calculator
    assert_equal({ "Action groups: Heritage" => 0, "Branches: Waikato" => 20, "Farm Forestry Timbers" => 40 },
                 levies(calc.quote(term: Term.year(2027), level: "small", main_group_levy_waived: true, main_group: 32, groups: [21, 229])))
    assert_equal({ "Farm Forestry Timbers" => 0, "Branches: Waikato" => 20 },
                 levies(calc.quote(term: Term.year(2027), level: "small", main_group_levy_waived: true, main_group: 229, groups: [21])))
    assert_equal({ "Branches: Waikato" => 20 }, levies(calc.quote(term: Term.year(2027), level: "small", group_levies_waived: true, main_group: 21)),
                 "the waiver for all group levies is for organisations without main groups")
  end

  def test_without_main_groups
    calc = levels(main_group: false).calculator
    assert_equal({ "Branches: Waikato" => 20, "Action groups: Heritage" => 10 },
                 levies(calc.quote(term: Term.year(2027), level: "small", base_subscription_free: true, main_group_levy_waived: true, groups: [21, 32])),
                 "no main group, so life members pay group levies")
    assert_equal({ "Branches: Waikato" => 0, "Action groups: Heritage" => 0 },
                 levies(calc.quote(term: Term.year(2027), level: "small", group_levies_waived: true, groups: [21, 32])))
    assert_raises(PriceCalculator::InvalidChoice) { calc.quote(term: Term.year(2027), level: "small", main_group: 21) }
  end

  def test_names_sections_and_tracking_from_the_tree
    g = groups
    assert_equal [["Branches", %w[Waikato Auckland Otago]], ["Action groups", %w[Eucalypt Heritage]],
                  ["Farm Forestry Timbers", ["Farm Forestry Timbers"]]],
                 g.sections.map { |heading, gs| [heading.name, gs.map(&:name)] }
    assert_equal [["Branch", "Eucalypt"]], levels.calculator.quote(term: Term.year(2027), level: "small", groups: [31]).lines.last.tracking
  end

  def test_only_offered_groups
    closed = groups(records: records.map { |r| r.group_id == 23 ? r.with(active: false) : r })
    assert_raises(PriceCalculator::InvalidChoice) { closed.lines(years: 1, groups: [23]) }
    assert_raises(PriceCalculator::InvalidChoice) { groups.lines(years: 1, groups: [2]) }
    assert_equal [["Branches", %w[Waikato Auckland]]], closed.sections.first(1).map { |h, gs| [h.name, gs.map(&:name)] }
  end

  def test_no_subscription_groups_no_choices
    plain = Levels.new(levels.to_a, multiple_levels: true)
    assert_raises(PriceCalculator::InvalidChoice) { plain.calculator.quote(term: Term.year(2027), level: "small", groups: [21]) }
  end

  def test_the_import
    heritage = records.find { _1.group_id == 32 }
    assert_equal [10, "4-2510", "2-3510", nil, "2-3510"],
                 [heritage.annual_levy, heritage.current_account_code, heritage.advance_account_code,
                  heritage.admin_current_account_code, heritage.admin_advance_account_code]
    assert_equal [21, 22, 23, 31, 32, 229], groups.group_ids, "in tree order"
  end

  def test_checks
    bad = [SubscriptionGroup.new(group_id: 2, current_account_code: "1"), SubscriptionGroup.new(group_id: 80, current_account_code: "1"),
           SubscriptionGroup.new(group_id: 99, current_account_code: "1"), SubscriptionGroup.new(group_id: 21, annual_levy: -1, current_account_code: "1"),
           SubscriptionGroup.new(group_id: 22), SubscriptionGroup.new(group_id: 23, current_account_code: "1"),
           SubscriptionGroup.new(group_id: 23, current_account_code: "1")]
    errors = SubscriptionGroups.errors(bad, tree: TREE, members_group_id: 1, excluded_group_ids: [80])
    below = "isn't a group below the members group with no groups below it"
    assert_includes errors, [2, below], "a heading"
    assert_includes errors, [80, below], "a magazine group"
    assert_includes errors, [99, below]
    assert_includes errors, [21, "needs a levy of 0 or more"]
    assert_includes errors, [22, "needs an account code for its levy"]
    assert_includes errors, [23, "has more than one levy"]
    assert_raises(SubscriptionGroups::Invalid) { groups(records: bad) }
  end
end
