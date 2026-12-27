require "test_helper"

class PriceCalculatorTest < Minitest::Test
  include MembershipFixtures

  def test_a_full_year
    draft = calculator.quote(term: Term.year(2026), level: "medium")
    assert_equal({ "medium" => 100, "admin" => 34 }, amounts(draft))
    assert_equal 134, draft.total
  end

  def test_joining_part_way_through_the_year
    draft = calculator.quote(term: Term.rest_of_year(d("2026-06-01")), level: "small")
    assert_equal({ "small" => 25, "admin" => 17 }, amounts(draft))
  end

  def test_a_year_and_a_half
    term = Term.new(begins_on: d("2026-01-01"), expires_on: d("2027-06-01"))
    draft = calculator.quote(term:, level: "small", add_ons: ["directory"])
    assert_equal({ "small" => 75, "admin" => 51, "directory" => 90 }, amounts(draft))
  end

  def test_daily_proration
    draft = calculator(proration: Proration::Daily.new)
      .quote(term: Term.new(begins_on: d("2026-07-02"), expires_on: d("2026-12-31")), level: "large")
    assert_equal BigDecimal("100.27"), amounts(draft)["large"] # 183 days of 365, of 200
  end

  def test_life_members_pay_no_waived_fees
    draft = calculator.quote(term: Term.year(2026), level: "small", add_ons: ["directory"], base_subscription_free: true)
    assert_equal({ "small" => 50, "admin" => 0, "directory" => 60 }, amounts(draft))
  end

  def test_fee_lines_are_refundable_and_carry_their_accounts
    line = calculator.quote(term: Term.year(2026), level: "large").lines.first
    assert line.refundable
    assert_equal "Large business", line.description
    assert_equal "4-1403", line.account_code(advance: false)
    assert_equal "2-3350", line.account_code(advance: true)
  end

  def test_products
    book = Product.new(id: 3, name: "Timber guide", price: "24.50", account_code: "4-3000")
    draft = calculator.quote(term: Term.year(2026), level: "small", products: { book => 2, Product.new(id: 4, name: "Map", price: 5, account_code: "x") => 0 })
    line = draft.lines.last
    assert_equal [:product, "3", 2, BigDecimal("24.5"), BigDecimal("49")], [line.kind, line.key, line.quantity, line.unit_amount, line.amount]
    # Charged to the cent, as Dean decided (16 December 2026). NZFFA's
    # Order#add_extra_products_from_params_hash charged whole dollars,
    # $24.50 x 2 as $48, on a line named "2x Timber guide (3)".
    old = File.read(File.expand_path("../legacy/nzffa/order.rb", __dir__))
    assert_includes old, "amount: (product.price.to_i * actual_amount.to_i))"
    assert_includes old, 'particular: "#{actual_amount}x #{product.name} (#{idstring.to_i})",'
    refute line.refundable
    assert_equal 133, draft.total
  end

  def test_choices_are_checked
    assert_raises(PriceCalculator::InvalidChoice) { calculator.quote(term: Term.year(2026), level: "huge") }
    assert_raises(PriceCalculator::InvalidChoice) { calculator.quote(term: Term.year(2026), level: "directory") }
    assert_raises(PriceCalculator::InvalidChoice) { calculator.quote(term: Term.year(2026), level: "small", add_ons: ["admin"]) }
    assert_raises(PriceCalculator::InvalidChoice) { calculator.quote(term: Term.year(2026), level: "small", add_ons: ["medium"]) }
  end

  def test_choosing_an_add_on_twice_charges_once
    draft = calculator.quote(term: Term.year(2026), level: "small", add_ons: ["directory", :directory])
    assert_equal 1, draft.lines.count { |line| line.key == "directory" }
  end

  def test_fees_must_be_valid
    assert_raises(ArgumentError) { Fee.new(key: "a", name: "A", annual_price: 1, required: true) }
    assert_raises(ArgumentError) { Fee.new(key: "a", name: "A", annual_price: 1, kind: :branch) }
    assert_raises(ArgumentError) { PriceCalculator.new(fees: stnz_fees + [stnz_fees.first]) }
  end
end
