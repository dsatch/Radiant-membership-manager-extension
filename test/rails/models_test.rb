require "rails/test_helper"

module RadiantMembershipManager
  # The models' rules, as the old Subscription, Order and ReaderMixin had
  # them, on the generic tables.
  class ModelsTest < ActiveSupport::TestCase
    TODAY = Date.new(2026, 6, 15)

    setup do
      @n = 0
      Radiant::Config["membership.secretary_group_id"] = nil
      Radiant::Config["membership.resigned_group_id"] = nil
      Radiant::Config["membership.placeholder_email_domain"] = nil
      Radiant::Config["membership.special_cases"] = nil
      Radiant::Config["membership.pricing.life_member_codes"] = nil
    end

    def reader(**attrs)
      @n += 1
      RadiantReader::Reader.create!(forename: "Ann", surname: "Member #{@n}", email: "ann#{@n}@example.nz",
                                    password: "password1", password_confirmation: "password1",
                                    post_line1: "1 Tree Road", post_city: "Rotorua", postcode: "3010", **attrs)
    end

    def subscription(reader, begins_on:, expires_on:, paid_on: nil, cancelled_on: nil)
      sub = Subscription.create!(reader:, begins_on:, expires_on:, cancelled_on:)
      Order.create!(subscription: sub, order_lines: [OrderLine.new(kind: "levy", particular: "level", amount: 50)],
                    paid_on:, payment_method: paid_on && "Cheque")
      sub
    end

    test "a new subscription runs from today to the end of the year" do
      travel_to(TODAY) do
        sub = Subscription.new
        assert_equal TODAY, sub.begins_on
        assert_equal Date.new(2026, 12, 31), sub.expires_on
      end
    end

    test "active means paid after 2001, not cancelled, and running" do
      r = reader
      paid = subscription(r, begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 1, 5))
      unpaid = subscription(r, begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31))
      old_marker = subscription(r, begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2001, 1, 1))
      cancelled = subscription(r, begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31),
                                  paid_on: Date.new(2026, 1, 5), cancelled_on: Date.new(2026, 2, 1))
      last_year = subscription(r, begins_on: Date.new(2025, 1, 1), expires_on: Date.new(2025, 12, 31), paid_on: Date.new(2025, 1, 5))

      assert_equal [paid], Subscription.active(TODAY).to_a
      assert paid.active?(TODAY)
      [unpaid, cancelled, last_year].each { |sub| refute sub.active?(TODAY), sub.id.to_s }
      # Kept as before: the old active? method counted any paid date, so it
      # disagrees with the query about an order marked paid on 1 January 2001.
      assert old_marker.active?(TODAY)
      assert_equal [paid, last_year].sort_by(&:id), Subscription.active_anytime.to_a.sort_by(&:id)
      assert_equal paid, r.active_subscription(TODAY)
      assert r.has_active_subscription?(TODAY)
      # Its last day counts.
      assert paid.active?(Date.new(2026, 12, 31))
      refute paid.active?(Date.new(2027, 1, 1))
    end

    test "next year's subscription is found by its dates (fixed: the old check never found one)" do
      r = reader
      refute r.has_subscription_for_next_year?(TODAY)
      next_year = subscription(r, begins_on: Date.new(2027, 1, 1), expires_on: Date.new(2027, 12, 31), paid_on: TODAY)
      assert_equal next_year, r.subscription_for_next_year(TODAY)
      last_year = subscription(r, begins_on: Date.new(2025, 1, 1), expires_on: Date.new(2025, 12, 31), paid_on: Date.new(2025, 2, 1))
      assert_equal last_year, Subscription.last_year_subscription_for(r, TODAY)
    end

    test "current, most recent and last paid subscriptions" do
      r = reader
      paid = subscription(r, begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 1, 5))
      unpaid = subscription(r, begins_on: Date.new(2026, 6, 1), expires_on: Date.new(2026, 12, 31))
      assert_equal unpaid, Subscription.current_subscription_for(r, TODAY)
      assert_equal unpaid, Subscription.most_recent_subscription_for(r)
      assert_equal paid, Subscription.last_paid_subscription_for(r)
      # The abandoned, unpaid subscription is used again.
      assert_equal unpaid, r.threatening_duplicate_subscription
      unpaid.order.update!(paid_on: TODAY, payment_method: "Online")
      assert_nil r.threatening_duplicate_subscription
      # Ending on its last day isn't current (the old query used expires_on > today).
      assert_nil Subscription.current_subscription_for(r, Date.new(2026, 12, 31))
    end

    test "an order's amount is its lines' total, never below 0" do
      sub = Subscription.create!(reader: reader)
      order = Order.create!(subscription: sub, order_lines: [OrderLine.new(amount: 50), OrderLine.new(amount: "12.50")])
      assert_equal BigDecimal("62.5"), order.amount
      refund = Order.create!(subscription: Subscription.create!(reader: reader),
                             order_lines: [OrderLine.new(amount: 20), OrderLine.new(amount: -30)])
      assert_equal 0, refund.amount
    end

    test "an unpaid order that costs nothing is paid today with no charge" do
      travel_to(TODAY) do
        order = Order.create!(subscription: Subscription.create!(reader: reader), order_lines: [OrderLine.new(amount: 0)])
        assert_equal TODAY, order.paid_on
        assert_equal "NoCharge", order.payment_method
      end
    end

    test "a paid order needs a known payment method" do
      order = Order.new(subscription: Subscription.create!(reader: reader), order_lines: [OrderLine.new(amount: 5)],
                        paid_on: TODAY)
      refute order.valid?
      assert_includes order.errors[:payment_method], "can't be blank" # OrderPayment's own wording, as before
      order.payment_method = "Bitcoin"
      refute order.valid?
      assert_includes order.errors[:payment_method], "is not included in the list"
      order.payment_method = "Direct Credit"
      assert order.valid?
    end

    test "an order paid online can't be deleted" do
      order = Order.create!(subscription: Subscription.create!(reader: reader), order_lines: [OrderLine.new(amount: 5)],
                            paid_on: TODAY, payment_method: "Online")
      refute order.destroy
      assert Order.exists?(order.id)
      assert_includes order.errors[:base], "You cannot delete an order that has been paid online"
      order.update!(payment_method: "Cheque")
      assert order.destroy
    end

    test "marking an order paid cancels the subscription it replaces" do
      travel_to(TODAY) do
        r = reader
        old = subscription(r, begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 1, 5))
        upgrade = Order.create!(subscription: Subscription.create!(reader: r), old_subscription: old,
                                order_lines: [OrderLine.new(amount: 20)])
        assert_nil old.reload.cancelled_on
        upgrade.update!(paid_on: TODAY, payment_method: "Online")
        assert_equal TODAY, old.reload.cancelled_on
      end
    end

    test "orders list newest first, and the Xero scopes" do
      sub = Subscription.create!(reader: reader)
      first = Order.create!(subscription: sub, order_lines: [OrderLine.new(amount: 5)], created_at: 2.days.ago)
      second = Order.create!(subscription: Subscription.create!(reader: reader), order_lines: [OrderLine.new(amount: 5)],
                             xero_id: "abc")
      assert_equal [second, first], Order.where(id: [first, second]).to_a
      assert_equal [first], Order.where(id: [first, second]).not_synced_to_xero.to_a
      assert_equal [second], Order.where(id: [first, second]).synced_to_xero.to_a
      second.update!(needs_xero_update: true)
      assert_equal [second, first], Order.where(id: [first, second]).not_synced_to_xero.to_a
    end

    test "a product line's quantity, from its particular" do
      assert_equal 2, OrderLine.new(particular: "2x Book (3)").quantity
      assert_nil OrderLine.new(particular: "Admin levy").quantity
    end

    test "readers need an address where there's a magazine, and get the next member number" do
      bare = RadiantReader::Reader.new(forename: "Bo", surname: "Bare", email: "bo@example.nz",
                                       password: "password1", password_confirmation: "password1")
      Radiant::Config["membership.features.magazine?"] = "false"
      assert bare.valid?, bare.errors.full_messages.to_sentence
      Radiant::Config["membership.features.magazine?"] = "true"
      assert bare.valid?, "only to join"
      bare.joining = true
      refute bare.valid?
      %i[post_line1 post_city postcode].each { |field| assert bare.errors.added?(field, :blank), field.to_s }
      # The reader gem's own checks aren't doubled.
      bare.email = nil
      bare.valid?
      assert_equal 1, bare.errors.where(:email, :blank).size

      first = reader
      second = reader
      assert_equal first.membership_id + 1, second.membership_id
      kept = reader(membership_id: 500)
      assert_equal 500, kept.membership_id
      assert_equal 501, reader.membership_id
      taken = RadiantReader::Reader.new(forename: "Di", surname: "Dup", email: "di@example.nz", password: "password1",
                                        password_confirmation: "password1", post_line1: "x", post_city: "y",
                                        postcode: "1", membership_id: 500)
      refute taken.valid?
      assert taken.errors.added?(:membership_id, :taken, value: 500)
    end

    test "a reader's name is forename and surname, without double spaces" do
      assert_equal "Ann Smith", RadiantReader::Reader.new(forename: "Ann ", surname: " Smith").name
      assert_nil RadiantReader::Reader.new(forename: "Ann").name
    end

    test "placeholder addresses, special cases and role groups come from the settings" do
      r = reader(email: "1234@nzffa.org.nz", special_cases: "107 204")
      assert r.has_real_email_address?
      Radiant::Config["membership.placeholder_email_domain"] = "nzffa.org.nz"
      refute r.has_real_email_address?
      refute r.life_member?
      Radiant::Config["membership.special_cases"] = "Life member = 107\nDirect debit = 204"
      Radiant::Config["membership.pricing.life_member_codes"] = "107"
      assert r.life_member?

      secretaries = RadiantReader::Group.create!(name: "Secretaries")
      refute r.secretary?
      Radiant::Config["membership.secretary_group_id"] = secretaries.id.to_s
      refute r.secretary?
      r.groups << secretaries
      assert r.secretary?
      refute r.resigned?
    end

    test "the stored records turn into the rules' records" do
      level = LevelRecord.create!(key: "small", name: "Small", annual_price: "50.5", current_account_code: "4-1400")
      assert_equal Level.new(key: "small", name: "Small", annual_price: BigDecimal("50.5"), current_account_code: "4-1400"),
                   level.to_rule
      group = RadiantReader::Group.create!(name: "Waikato")
      levy = SubscriptionGroupRecord.create!(group:, annual_levy: 10, current_account_code: "4-1100")
      assert_equal({ current: "4-1100" }, levy.to_rule.levy_account_codes)
      refute SubscriptionGroupRecord.new(group:).valid?
      tier = MagazineTierRecord.create!(key: "nz", name: "New Zealand", price_per_copy: 40)
      assert_equal "nz", tier.to_rule.key
      product = ProductRecord.create!(name: "Book", price: "19.95", xero_account: "4-3580")
      assert_equal BigDecimal("19.95"), product.to_rule.price
    end

    test "the Xero tokens are stored encrypted" do
      XeroConnection.create!(tenant_id: "t", access_token: "secret-access", refresh_token: "secret-refresh",
                             expires_at: 1.hour.from_now.to_i)
      raw = ActiveRecord::Base.connection.select_one("SELECT access_token, refresh_token FROM xero_connections")
      refute_includes raw.values.join, "secret"
      assert_equal "secret-access", XeroConnection.current.access_token
      assert XeroConnection.current.active?
    end
  end
end
