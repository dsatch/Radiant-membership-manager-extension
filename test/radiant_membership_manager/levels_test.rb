require "test_helper"
require "json"
require "open3"
require "rbconfig"

class LevelsTest < Minitest::Test
  include MembershipFixtures

  ROOT = File.expand_path("../..", __dir__)
  StnzLevels = RadiantMembershipManager::Legacy::StnzLevels

  SETTINGS = {
    "stnz.business_size_small_levy" => "50", "stnz.business_size_medium_levy" => "100",
    "stnz.business_size_large_levy" => "200", "stnz.admin_levy" => "34", "stnz.full_member_marketplace_levy" => "60",
    "stnz.fft_marketplace_group_id" => "229"
  }.freeze
  # Odd values the old settings could hold: cents and blanks.
  ODD_SETTINGS = SETTINGS.merge("stnz.business_size_small_levy" => "75.50", "stnz.full_member_marketplace_levy" => "").freeze
  MARKETPLACE_CODES = "4-1500,2-3360,4-1010"
  ADMIN_CODES = { current: "4-1000", advance: "2-3300" }.freeze

  def stnz_levels(settings = SETTINGS, admin: ADMIN_CODES)
    StnzLevels.records(settings:, admin_levy_account_codes: admin)
  end

  # The marketplace group directly below a members group, as Specialty
  # Timbers would arrange it.
  TREE = Groups.new([Groups::Group.new(id: 1, name: "Members"),
                     Groups::Group.new(id: 229, name: "Farm Forestry Timbers", ancestry: "1")])

  def stnz_groups(settings = SETTINGS)
    SubscriptionGroups.new([StnzLevels.marketplace_group(settings:, account_codes: MARKETPLACE_CODES)], tree: TREE, members_group_id: 1)
  end

  def level(**changes) = Level.new(key: "small", name: "Small", annual_price: 50, current_account_code: "4-1400", **changes)

  # --- the old code, side by side ---------------------------------------

  CASES = [
    # size, marketplace, life member, advance, term
    ["small", false, false, false, ["2027-01-01", "2027-12-31"]],
    ["medium", true, false, false, ["2026-06-20", "2026-12-31"]],
    ["large", true, true, false, ["2026-03-01", "2026-12-31"]],
    ["small", true, false, true, ["2027-01-01", "2027-12-31"]],
    ["large", false, true, true, ["2026-11-20", "2027-12-31"]],
    ["medium", false, false, true, ["2026-12-13", "2027-12-31"]]
  ].freeze

  # Runs the old CreateOrder and Order#add_order_lines_to_invoice in a
  # separate Ruby, with the old StnzSettings reading the given settings,
  # and ActiveRecord, readers, groups and the Xero invoice stubbed. There
  # is no group named "Admin Levy", as on the live site.
  def old_results(settings)
    script = <<~'RUBY'
      require "json"
      require "date"
      require "active_support"
      require "active_support/core_ext"
      root, settings, codes, cases = ARGV[0], JSON.parse(ARGV[1]), ARGV[2], JSON.parse(ARGV[3])
      module ActiveRecord; class Base
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
      end; end
      module Radiant; module Config; class << self; attr_accessor :values; def [](key) = values[key]; end; end; end
      Radiant::Config.values = settings
      load File.join(root, "legacy/lib/stnz_settings.rb")
      load File.join(root, "legacy/lib/calculates_subscription_levy.rb")
      load File.join(root, "legacy/app/models/order.rb")
      load File.join(root, "legacy/lib/create_order.rb")
      OrderLine = Struct.new(:kind, :particular, :amount, keyword_init: true)
      class Order
        attr_accessor :subscription, :amount, :advance
        def order_lines = (@lines ||= [])
        def add_charge(**line) = order_lines << OrderLine.new(**line)
        def advance_payment? = advance
      end
      class Group
        def self.find_by_name(_) = nil
        def self.fft_group = Struct.new(:account_codes).new(ARGV[2])
      end
      Reader = Struct.new(:life) do
        def is_life_member? = life
        def is_branch_life_member? = false
      end
      Subscription = Struct.new(:business_size, :belongs_to_fft, :reader, :begins_on, :expires_on) do
        def length_in_years = CalculatesSubscriptionLevy.subscription_length(begins_on, expires_on)
      end
      class Invoice
        attr_reader :lines
        def add_line_item(**line) = ((@lines ||= []) << line) && Object.new.tap { |li| def li.add_tracking(*) = nil }
      end
      out = cases.map do |size, market, life, advance, (begins, expires)|
        sub = Subscription.new(size, market, Reader.new(life), Date.parse(begins), Date.parse(expires))
        order = CreateOrder.from_subscription(sub)
        order.advance = advance
        invoice = Invoice.new
        order.add_order_lines_to_invoice(invoice)
        { "charges" => order.order_lines.map { |l| [l.kind, l.particular, format("%.2f", l.amount)] },
          "invoice" => invoice.lines.to_a.map { |l| [l[:description], l[:account_code], format("%.2f", l[:unit_amount])] } }
      end
      puts JSON.generate(out)
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, ROOT, JSON.generate(settings), MARKETPLACE_CODES, JSON.generate(CASES))
    assert status.success?, err
    JSON.parse(out)
  end

  def new_results(settings)
    calc = Levels.new(stnz_levels(settings), multiple_levels: true, subscription_groups: stnz_groups(settings)).calculator
    CASES.map do |size, market, life, advance, (begins, expires)|
      term = Term.new(begins_on: d(begins), expires_on: d(expires))
      draft = calc.quote(term:, level: size, groups: market ? [229] : [], base_subscription_free: life)
      draft.lines.to_h { |l| [l.key, [l.description, l.account_code(advance:), format("%.2f", l.amount)]] }
    end
  end

  def test_the_import_charges_and_invoices_as_the_old_code_did
    [SETTINGS, ODD_SETTINGS].each do |settings|
      old_results(settings).zip(new_results(settings), CASES).each do |old, new, kase|
        size, market = kase
        charges = old["charges"].to_h { |kind, _particular, amount| [kind, amount] }
        assert_equal charges["admin_levy"], new["admin"][2], "admin levy amount #{kase}"
        assert_equal charges["business_size_levy"], new[size][2], "size levy amount #{kase}"
        if market
          assert_equal charges["fft_marketplace_levy"], new["group-229"][2], "marketplace levy amount #{kase}"
        else
          assert_nil charges["fft_marketplace_levy"]
          assert_nil new["group-229"]
        end
        expected = [new[size]]
        # The marketplace levy is now the marketplace group's levy, named by
        # the group, instead of "FFT marketplace levy - fft membership".
        expected << ["FFT marketplace levy - fft membership", *new["group-229"].drop(1)] if market
        assert_equal "Farm Forestry Timbers", new["group-229"][0] if market
        # The old invoice left the admin levy off; the new one includes it.
        assert_equal expected, old["invoice"], "invoice lines #{kase}"
        refute_empty new["admin"][1].to_s, "the admin levy goes to the accounts now"
      end
    end
  end

  # --- the import -------------------------------------------------------

  def test_the_import_reads_whole_dollars_as_the_old_settings_did
    levels = stnz_levels(ODD_SETTINGS).to_h { |l| [l.key, l.annual_price] }
    assert_equal 75, levels["small"]
    assert_equal 0, stnz_groups(ODD_SETTINGS).first.annual_levy
  end

  def test_the_import_needs_the_admin_levy_account_codes
    error = assert_raises(Levels::Invalid) { Levels.new(stnz_levels(admin: {}), multiple_levels: true) }
    assert_equal [["admin", "needs an account code"]], error.errors
  end

  def test_the_import_keeps_the_keys_subscriptions_hold
    assert_equal %w[small medium large admin], stnz_levels.map(&:key)
    levels = Levels.new(stnz_levels, multiple_levels: true)
    assert_equal %w[small medium large], levels.offered_levels.map(&:key)
    assert_equal %w[admin], levels.offered_add_ons.map(&:key)
    assert_equal [229], stnz_groups.group_ids, "the marketplace levy is its group's"
    assert levels.find("admin").required
    assert levels.find("admin").waived_for_life_members
  end

  def test_the_import_matches_the_fees_already_tested
    fees = Levels.new(stnz_levels, multiple_levels: true).map(&:to_fee).to_h { |f| [f.key, f] }
    stnz_fees.reject { _1.key == "directory" }.each do |fee|
      assert_equal fee.annual_price, fees[fee.key].annual_price, fee.key
      assert_equal fee.kind, fees[fee.key].kind, fee.key
      assert_equal fee.required, fees[fee.key].required, fee.key
    end
  end

  # --- levels -----------------------------------------------------------

  def test_inactive_levels_are_not_offered
    levels = Levels.new([level, level(key: "old", name: "Old", active: false)])
    assert_equal ["small"], levels.offered.map(&:key)
    assert_equal "Old", levels.find("old").name, "still there for subscriptions already on it"
    assert_raises(PriceCalculator::InvalidChoice) do
      levels.calculator.quote(term: Term.year(2027), level: "old")
    end
  end

  def test_offered_in_position_order
    levels = Levels.new([level(key: "b", position: 2), level(key: "a", position: 2), level(key: "c", position: 1)], multiple_levels: true)
    assert_equal %w[c a b], levels.offered.map(&:key)
  end

  def test_a_blank_advance_code_falls_back_to_the_current_one
    fee = level(advance_account_code: " ").to_fee
    assert_equal({ current: "4-1400" }, fee.account_codes)
  end

  def test_checks_each_level
    bad = [
      level(key: "Small"), level(key: "x", name: " "), level(key: "y", annual_price: -1),
      level(key: "z", annual_price: "lots"), level(key: "w", current_account_code: ""),
      level(key: "v", required: true), level(key: "u", kind: :extra),
      level(key: "dup"), level(key: "dup", kind: :add_on)
    ]
    errors = Levels.errors(bad, multiple_levels: true)
    assert_includes errors, ["Small", "must be lower-case letters, digits, - and _"]
    assert_includes errors, ["x", "needs a name"]
    assert_includes errors, ["y", "needs a price of 0 or more"]
    assert_includes errors, ["z", "needs a price of 0 or more"]
    assert_includes errors, ["w", "needs an account code"]
    assert_includes errors, ["v", "can't be required; members choose one level"]
    assert_includes errors, ["u", "must be a level or an add-on"]
    assert_includes errors, ["dup", "is used by more than one level or add-on"]
    assert_equal 8, errors.size
  end

  def test_one_level_unless_levels_are_switched_on
    two = [level, level(key: "large", name: "Large")]
    assert_includes Levels.errors(two), ["levels", "only one level can be offered unless membership levels are switched on"]
    assert_empty Levels.errors(two, multiple_levels: true)
    assert_empty Levels.errors([level, level(key: "old", name: "Old", active: false)]), "an old level that's no longer offered is fine"
  end

  def test_with_one_level_members_are_not_asked_to_choose
    levels = Levels.new([level(key: "member", name: "Membership", annual_price: 80)])
    draft = levels.calculator.quote(term: Term.year(2027))
    assert_equal({ "member" => BigDecimal(80) }, amounts(draft))
  end

  def test_with_levels_switched_on_members_must_choose
    levels = Levels.new([level, level(key: "large", name: "Large")], multiple_levels: true)
    assert_raises(PriceCalculator::InvalidChoice) { levels.calculator.quote(term: Term.year(2027)) }
  end

  def test_levels_describe_who_they_are_for
    l = level(key: "medium", name: "Medium forest", description: "11 to 40 hectares planted")
    assert_equal "11 to 40 hectares planted", Levels.new([l]).find("medium").description
  end

  def test_at_least_one_level_must_be_offered
    assert_includes Levels.errors([level(active: false)]), ["levels", "at least one level must be offered"]
    assert_includes Levels.errors([level(kind: :add_on)]), ["levels", "at least one level must be offered"]
  end
end
