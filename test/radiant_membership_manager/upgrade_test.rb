require "test_helper"

class UpgradeTest < Minitest::Test
  include MembershipFixtures

  def setup
    @year = Term.year(2026)
    @paid = calculator.quote(term: @year, level: "small").lines # small 50, admin 34
    @upgrade = Upgrade.new(calculator:)
  end

  # Old spec: 5 September is three quarters through the year, so a
  # quarter of what was paid is credited. The new admin levy and the
  # admin levy credit are both a quarter year's, so they cancel.
  def test_upgrading_three_quarters_through_the_year
    draft = @upgrade.quote(current_lines: @paid, current_term: @year, on: d("2026-09-05"),
                           term: Term.rest_of_year(d("2026-09-05")), level: "medium")
    assert_equal({ "medium" => 25, "small" => BigDecimal("-12.5") }, amounts(draft))
    assert_equal BigDecimal("12.5"), draft.credit
    assert_equal BigDecimal("12.5"), draft.total
  end

  def test_on_the_first_day_everything_unchanged_cancels
    draft = @upgrade.quote(current_lines: @paid, current_term: @year, on: d("2026-01-01"),
                           term: @year, level: "medium", add_ons: ["marketplace"])
    assert_equal({ "medium" => 100, "marketplace" => 60, "small" => -50 }, amounts(draft))
    assert_equal 110, draft.total
  end

  def test_only_refundable_lines_are_credited
    book = Line.new(kind: :product, key: "3", description: "Book", unit_amount: 30)
    card = Line.new(kind: :surcharge, key: "surcharge", description: "Card", unit_amount: 2)
    draft = @upgrade.quote(current_lines: @paid + [book, card], current_term: @year, on: d("2026-01-01"),
                           term: @year, level: "medium")
    assert_equal({ "medium" => 100, "small" => -50 }, amounts(draft))
  end

  def test_after_the_term_ends_there_is_no_credit
    draft = @upgrade.quote(current_lines: @paid, current_term: @year, on: d("2027-01-05"),
                           term: Term.year(2027), level: "medium")
    assert_equal 0, draft.credit
  end

  def test_refunds_keep_the_original_accounts
    draft = @upgrade.quote(current_lines: @paid, current_term: @year, on: d("2026-01-01"),
                           term: @year, level: "large")
    refund = draft.refunds.first
    assert_equal ["small", "4-1400"], [refund.key, refund.account_code(advance: false)]
    refute refund.refundable
  end
end
