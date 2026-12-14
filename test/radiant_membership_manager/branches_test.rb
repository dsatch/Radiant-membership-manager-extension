require "test_helper"
require "json"
require "open3"
require "rbconfig"

class BranchesTest < Minitest::Test
  include MembershipFixtures

  OLD = File.expand_path("../legacy/nzffa", __dir__)

  # Made-up branches and action groups, as NZFFA's reader groups were.
  GROUPS = [
    { id: 21, name: "Waikato", kind: :branch, annual_levy: 20, account_codes: "4-2100,2-3400,4-1100" },
    { id: 22, name: "Auckland", kind: :branch, annual_levy: 25, account_codes: "4-2110,2-3410,4-1110" },
    { id: 23, name: "Otago", kind: :branch, annual_levy: 15, account_codes: "4-2120,2-3420,4-1120" },
    { id: 31, name: "Eucalypt", kind: :action_group, annual_levy: 30, account_codes: "4-2500,2-3500,4-1050" },
    { id: 32, name: "Heritage", kind: :action_group, annual_levy: 10, account_codes: "4-2510,2-3510" }
  ].freeze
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

  def branches = Branches.new(Legacy::NzffaBranches.records(GROUPS))
  def key(name) = Legacy::NzffaBranches.key_for(name)

  # NZFFA's forest sizes as levels, as an organisation would set them up.
  def levels
    sizes = SIZES.each_with_index.map do |(size, price), i|
      Level.new(key: %w[small medium large][i], name: "Area levy #{size}", annual_price: price, position: i,
                current_account_code: %w[4-1400 4-1402 4-1403][i], advance_account_code: "2-3350", waived_for_life_members: true)
    end
    admin = Level.new(key: "admin", name: "Admin levy", annual_price: ADMIN_LEVY, kind: :add_on, required: true,
                      waived_for_life_members: true, current_account_code: "4-1000")
    Levels.new(sizes + [admin], multiple_levels: true, branches:)
  end

  def new_results
    calc = levels.calculator
    CASES.map do |main, chosen, groups, size, life, branch_life, paid, advance, (begins, expires)|
      draft = calc.quote(term: Term.new(begins_on: d(begins), expires_on: d(expires)), level: %w[small medium large][SIZES.keys.index(size)],
                         life_member: life || branch_life, paid_branch_life_member: paid,
                         main_branch: key(main), branches: chosen.map { key(_1) }, action_groups: groups.map { key(_1) })
      { "amounts" => draft.lines.map { |l| [l.description, format("%.2f", l.amount)] }.sort,
        "invoice" => draft.lines.map { |l| [l.description, l.account_code(advance:), format("%.2f", l.amount), l.tracking.map(&:to_a)] }.sort }
    end
  end

  def test_charges_and_invoices_as_nzffa_did
    old_results.zip(new_results, CASES).each do |old, new, kase|
      assert_equal old["invoice"], new["invoice"], "invoice lines #{kase.first(4)}"
      assert_equal old["charges"].map(&:last).sort, new["amounts"].map(&:last).sort, "amounts #{kase.first(4)}"
    end
  end

  def test_the_admin_levy_goes_to_the_main_branch
    draft = levels.calculator.quote(term: Term.year(2027), level: "medium", main_branch: "auckland")
    admin = draft.lines.find { |l| l.key == "admin" }
    assert_equal({ current: "4-1110", advance: "2-3410" }, admin.account_codes)
    assert_equal [["Branch", "Auckland"]], admin.tracking
  end

  def test_without_a_main_branch_the_admin_levy_keeps_its_own_accounts
    draft = levels.calculator.quote(term: Term.year(2027), level: "medium")
    admin = draft.lines.find { |l| l.key == "admin" }
    assert_equal({ current: "4-1000" }, admin.account_codes)
    assert_empty admin.tracking
  end

  def test_the_main_branch_counts_once
    draft = levels.calculator.quote(term: Term.year(2027), level: "small", main_branch: "waikato", branches: %w[otago waikato])
    assert_equal %w[branch-waikato branch-otago], draft.lines.map(&:key).grep(/branch/)
  end

  def test_action_group_levies_are_never_waived
    draft = levels.calculator.quote(term: Term.year(2027), level: "small", life_member: true, paid_branch_life_member: true,
                                    main_branch: "waikato", action_groups: ["heritage"])
    assert_equal({ "branch-waikato" => 0, "action_group-heritage" => 10 }, draft.lines.select { _1.key.match?(/\A(branch|action_group)-/) }.to_h { [_1.key, _1.amount] })
  end

  def test_not_even_when_the_main_branch_is_an_action_group
    draft = levels.calculator.quote(term: Term.year(2027), level: "small", life_member: true,
                                    main_branch: "heritage", branches: ["otago"], action_groups: ["eucalypt"])
    assert_equal({ "branch-otago" => 15, "action_group-heritage" => 10, "action_group-eucalypt" => 30 },
                 draft.lines.select { _1.key.match?(/\A(branch|action_group)-/) }.to_h { [_1.key, _1.amount] })
  end

  def test_only_offered_branches
    closed = Branches.new(Legacy::NzffaBranches.records(GROUPS).map { |b| b.key == "otago" ? b.with(active: false) : b })
    assert_raises(PriceCalculator::InvalidChoice) { closed.lines(years: 1, branches: ["otago"]) }
    assert_raises(PriceCalculator::InvalidChoice) { branches.lines(years: 1, branches: ["eucalypt"]) }
    assert_raises(PriceCalculator::InvalidChoice) { branches.lines(years: 1, action_groups: ["waikato"]) }
  end

  def test_no_branches_no_branch_choices
    no_branches = Levels.new(levels.to_a, multiple_levels: true)
    assert_raises(PriceCalculator::InvalidChoice) { no_branches.calculator.quote(term: Term.year(2027), level: "small", main_branch: "waikato") }
  end

  def test_the_import
    b = Legacy::NzffaBranches.records(GROUPS)
    heritage = b.find { _1.key == "heritage" }
    assert_equal [:action_group, 10, "4-2510", "2-3510", nil, "2-3510", 32],
                 [heritage.kind, heritage.annual_levy, heritage.current_account_code, heritage.advance_account_code,
                  heritage.admin_current_account_code, heritage.admin_advance_account_code, heritage.group_id]
    assert_equal [21, 22, 23, 31, 32], branches.group_ids
    assert_equal "bay_of_plenty", Legacy::NzffaBranches.key_for("Bay of Plenty")
  end

  def test_checks
    bad = [Branch.new(key: "Bad", name: ""), Branch.new(key: "x", name: "X", annual_levy: -1, current_account_code: "1"),
           Branch.new(key: "y", name: "Y", kind: :club, current_account_code: "1"), Branch.new(key: "z", name: "Z")]
    errors = Branches.errors(bad)
    assert_includes errors, ["Bad", "must be lower-case letters, digits, - and _"]
    assert_includes errors, ["Bad", "needs a name"]
    assert_includes errors, ["x", "needs a levy of 0 or more"]
    assert_includes errors, ["y", "must be a branch or an action group"]
    assert_includes errors, ["z", "needs a Xero account code for its levy"]
  end
end
