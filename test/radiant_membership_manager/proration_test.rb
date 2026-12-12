require "test_helper"

class ProrationTest < Minitest::Test
  include MembershipFixtures

  def quarterly = Proration::Quarterly.new

  # The expectations from the old CalculatesSubscriptionLevy spec.
  def test_quarterly_lengths_match_the_old_code
    assert_equal 1, quarterly.years("2012-02-14", "2012-11-16")
    assert_equal 1, quarterly.years("2012-01-01", "2012-12-31")
    assert_equal Rational(1, 4), quarterly.years("2012-01-01", "2012-02-15")
    assert_equal Rational(1, 4), quarterly.years("2012-01-01", "2012-05-01")
    assert_equal Rational(5, 4), quarterly.years("2012-01-01", "2013-02-15")
  end

  def test_quarterly_rest_of_year_matches_the_old_code
    { "2012-01-01" => 1, "2012-02-14" => 1, "2012-02-15" => 0.75, "2012-02-16" => 0.75,
      "2012-05-14" => 0.75, "2012-05-15" => 0.5, "2012-08-14" => 0.5, "2012-08-15" => 0.25,
      "2012-11-14" => 0.25, "2012-11-15" => 0, "2012-12-21" => 0 }.each do |date, expected|
      assert_equal expected, quarterly.years(date, "2012-12-31"), date
    end
  end

  def test_a_quarter_day_on_the_first_day_does_not_count
    assert_equal Rational(3, 4), quarterly.years("2012-02-15", "2012-12-31")
  end

  def test_quarterly_days_can_be_changed
    half_years = Proration::Quarterly.new(days: [[6, 30], [12, 31]])
    assert_equal Rational(1, 2), half_years.years("2012-07-01", "2012-12-31")
  end

  def test_daily_counts_both_ends
    daily = Proration::Daily.new
    assert_equal 1, daily.years("2013-01-01", "2013-12-31")
    assert_equal Rational(1, 365), daily.years("2013-03-01", "2013-03-01")
    assert_equal 0, daily.years("2013-03-02", "2013-03-01")
  end

  def test_fraction_used
    year = Term.year(2012)
    assert_equal 0, Proration.fraction_used(year, on: d("2011-12-31"), policy: quarterly)
    assert_equal 0, Proration.fraction_used(year, on: d("2012-01-01"), policy: quarterly)
    assert_equal Rational(3, 4), Proration.fraction_used(year, on: d("2012-09-05"), policy: quarterly)
    assert_equal 1, Proration.fraction_used(year, on: d("2013-01-01"), policy: quarterly)
  end

  def test_fraction_used_of_a_term_too_short_to_count_is_all
    short = Term.new(begins_on: d("2012-03-01"), expires_on: d("2012-04-01"))
    assert_equal 1, Proration.fraction_used(short, on: d("2012-03-10"), policy: quarterly)
  end
end
