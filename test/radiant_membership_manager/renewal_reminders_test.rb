class RenewalRemindersTest < Minitest::Test
  include RadiantMembershipManager

  Sub = MemberSubscriptions::Subscription
  ON = Date.new(2026, 11, 14)

  def sub(id, year, paid: Date.new(year, 1, 5), cancelled: nil)
    Sub.new(id:, begins_on: Date.new(year, 1, 1), expires_on: Date.new(year, 12, 31), cancelled_on: cancelled, paid_on: paid,
            order_id: id, accounts_id: nil, choices: {})
  end

  def reader(id, *subs, email: "r#{id}@example.nz", opted_out: false)
    AdminSubscriptions::BatchReader.new(id:, postcode: "3010", email:, disallow_renewal_mails: opted_out, subscriptions: subs)
  end

  def reminded(*readers)
    RenewalReminders.to_remind(readers, on: ON, placeholder: ->(email) { email.end_with?("@trees.example.com") })
                    .map { |reader, sub| [reader.id, sub.id] }
  end

  def test_those_whose_paid_subscription_ends_this_year
    assert_equal [[1, 11], [2, 12]], reminded(reader(2, sub(12, 2026)), reader(1, sub(10, 2025), sub(11, 2026)))
  end

  def test_not_unpaid_cancelled_or_ended
    assert_empty reminded(reader(1, sub(1, 2026, paid: nil)), reader(2, sub(2, 2026, cancelled: ON)), reader(3, sub(3, 2025)))
  end

  def test_not_those_who_have_paid_for_next_year
    assert_empty reminded(reader(1, sub(1, 2026), sub(2, 2027, paid: ON)))
    assert_equal [[1, 1]], reminded(reader(1, sub(1, 2026), sub(2, 2027, paid: nil)))
  end

  def test_not_those_opted_out_or_without_an_email_address
    assert_empty reminded(reader(1, sub(1, 2026), opted_out: true), reader(2, sub(2, 2026), email: "12@trees.example.com"),
                          reader(3, sub(3, 2026), email: nil))
  end

  def test_once_each
    assert_equal [[1, 5]], reminded(reader(1, sub(5, 2026), sub(4, 2026)))
  end

  def test_days_left
    assert_equal 47, RenewalReminders.days_left(sub(1, 2026), ON)
  end
end
