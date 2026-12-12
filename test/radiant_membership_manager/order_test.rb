require "test_helper"

class OrderTest < Minitest::Test
  include MembershipFixtures

  def line(key, amount, kind: :level)
    Line.new(kind:, key:, description: key, unit_amount: amount, refundable: true)
  end

  def test_total_never_goes_below_zero
    draft = OrderDraft.new([line("small", 50), line("small", -80)])
    assert_equal 0, draft.total
    assert draft.no_charge?
    assert_equal 80, draft.credit
  end

  def test_remove_cancelling_lines
    draft = OrderDraft.new([line("admin", 34), line("medium", 100), line("admin", -34), line("small", -50)])
    draft.remove_cancelling_lines!
    assert_equal({ "medium" => 100, "small" => -50 }, amounts(draft))
  end

  def test_each_charge_cancels_only_one_refund
    draft = OrderDraft.new([line("admin", 34), line("admin", -34), line("admin", -34)])
    draft.remove_cancelling_lines!
    assert_equal [BigDecimal("-34")], draft.lines.map(&:amount)
  end

  def test_lines_of_different_kinds_do_not_cancel
    draft = OrderDraft.new([line("x", 10), line("x", -10, kind: :add_on)])
    assert_equal 2, draft.remove_cancelling_lines!.lines.size
  end

  def test_surcharge
    surcharge = Surcharge.new(rate: "0.023", account_code: "6-1180")
    draft = surcharge.apply(OrderDraft.new([line("medium", 100), line("admin", 34)]))
    card = draft.lines.last
    assert_equal [:surcharge, BigDecimal("3.08"), "6-1180", false], [card.kind, card.amount, card.account_code(advance: true), card.refundable]
    assert_equal BigDecimal("137.08"), draft.total
  end

  def test_no_surcharge_on_nothing
    surcharge = Surcharge.new(rate: "0.023", account_code: "6-1180")
    assert_nil surcharge.line_for(OrderDraft.new([line("small", 0)]))
    assert_nil Surcharge.new(rate: 0, account_code: "6-1180").line_for(OrderDraft.new([line("small", 50)]))
    assert_raises(ArgumentError) { Surcharge.new(rate: 2.3, account_code: "6-1180") }
  end

  def test_financial_year
    calendar = FinancialYear.new
    assert_equal d("2026-12-31"), calendar.end_on(d("2026-06-01"))
    refute calendar.advance?(Term.year(2026), today: d("2026-06-01"))
    assert calendar.advance?(Term.year(2027), today: d("2026-12-01"))
    assert_equal d("2027-01-01"), calendar.invoice_date(Term.year(2027), today: d("2026-12-01"))
    assert_equal d("2026-06-01"), calendar.invoice_date(Term.year(2026), today: d("2026-06-01"))

    march = FinancialYear.new(end_month: 3, end_day: 31)
    assert_equal d("2026-03-31"), march.end_on(d("2026-03-31"))
    assert_equal d("2027-03-31"), march.end_on(d("2026-04-01"))
    assert march.advance?(Term.year(2026), today: d("2026-02-01"))
    assert_equal d("2026-04-01"), march.invoice_date(Term.year(2026), today: d("2026-02-01"))
    assert_raises(Date::Error) { FinancialYear.new(end_month: 2, end_day: 30) }
  end

  def test_terms
    assert_equal Term.new(begins_on: d("2026-06-01"), expires_on: d("2026-12-31")), Term.rest_of_year("2026-06-01")
    assert Term.year(2026).cover?("2026-12-31")
    assert_raises(ArgumentError) { Term.new(begins_on: "2026-02-01", expires_on: "2026-01-01") }
  end
end
