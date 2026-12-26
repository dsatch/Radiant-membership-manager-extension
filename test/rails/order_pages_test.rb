require "rails/test_helper"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # Paying an order online through the chosen provider (here a fake one),
  # and the order's direct-credit details.
  class OrderPagesTest < ActionDispatch::IntegrationTest
    include MemberPages

    setup do
      travel_to Date.new(2026, 6, 15)
      settings("membership.back_office_emails" => "office@example.nz", "membership.contact_email" => "admin@example.nz")
    end

    def unpaid_order(**choices)
      sub = paid_subscription(begins_on: Date.new(2026, 6, 15), expires_on: Date.new(2026, 12, 31), paid_on: nil, **choices)
      sub.order
    end

    def answer(order, paid: true, amount: order.amount)
      @provider.answer = OnlinePayments::Result.new(reference: "Order:#{order.id}", paid:, amount:, message: paid ? "APPROVED" : "DECLINED")
    end

    def come_back = get("/orders/payment_finished", params: { sessionId: "s1" })

    test "paying sends the member to the provider for their own order" do
      stnz_pricing
      order = unpaid_order(level: "small")
      sign_in
      get "/orders/#{order.id}/make_payment"
      assert_redirected_to "https://pay.example/session/s1"
      assert_equal({ amount: order.amount, reference: "Order:#{order.id}",
                     return_url: "http://www.example.com/orders/payment_finished",
                     notification_url: "http://www.example.com/orders/payment_notification" }, @provider.started.first)
    end

    test "a reader can't pay or see another reader's order" do
      stnz_pricing
      order = unpaid_order(level: "small")
      RadiantReader::Reader.create!(forename: "Bob", surname: "Jones", email: "bob@example.nz", password: "Pinewood7",
                                    password_confirmation: "Pinewood7", activated_at: 1.year.ago,
                                    post_line1: "2 Tree Road", post_city: "Rotorua", postcode: "3010")
      sign_in("bob@example.nz")
      %w[make_payment show_payment_info].each do |page|
        get "/orders/#{order.id}/#{page}"
        assert_redirected_to "/subscriptions"
        assert_equal "You are not allowed to view the payment details for this order", flash[:error]
      end
      assert_nil @provider.started
    end

    test "a paid order: marked paid online, groups given, the office told" do
      nzffa_pricing
      past = RadiantReader::Group.create!(name: "Past members")
      settings("membership.past_members_group_id" => past.id.to_s)
      @ann.update!(group_ids: [past.id, @non_members.id, @newsletter.id])
      order = unpaid_order(level: "0-10", main_group: @waikato.id, groups: [@fft.id],
                           magazine: Magazine::Choice.new(tier: "australia", copies: 1))
      answer(order)
      come_back
      assert_response :success
      assert_select "p", /Your payment was successful/
      assert_select "a[href='http://www.example.com/subscriptions/print']", "Download and print your receipt"

      order.reload
      assert_equal [Date.new(2026, 6, 15), "Online"], [order.paid_on, order.payment_method]
      assert_equal [@members, @waikato, @fft, @tgm["australia"], @newsletter].map(&:id).sort, @ann.reload.group_ids.sort,
                   "out of past members and the non-members newsletter; into members, the chosen groups and the magazine's"
      mail = ActionMailer::Base.deliveries.last
      assert_equal ["office@example.nz"], mail.to
      assert_match "A new member has just paid", mail.body.to_s
    end

    test "without back-office addresses, the office isn't told and the member still sees it paid" do
      stnz_pricing
      settings("membership.back_office_emails" => "")
      order = unpaid_order(level: "small")
      answer(order)
      assert_no_difference(-> { ActionMailer::Base.deliveries.count { _1.to != ["ann@example.nz"] } }) { come_back }
      assert_select "p", /Your payment was successful/
      assert order.reload.paid?
    end

    test "a second paid order is a renewal to the office" do
      stnz_pricing
      paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 6, 1), paid_on: Date.new(2026, 1, 5), level: "small")
      order = unpaid_order(level: "small")
      answer(order)
      come_back
      assert_match(/renewal/, ActionMailer::Base.deliveries.last.subject)
    end

    test "paid twice (the member's return and the provider's notice), it's paid and told once" do
      stnz_pricing
      order = unpaid_order(level: "small")
      answer(order)
      post "/orders/payment_notification", params: { sessionId: "s1" }
      assert_response :ok
      assert order.reload.paid?
      assert_no_difference(-> { ActionMailer::Base.deliveries.count { _1.to != ["ann@example.nz"] } }) { come_back }
      assert_select "p", /Your payment was successful/
    end

    test "a declined payment: not paid, try again" do
      stnz_pricing
      order = unpaid_order(level: "small")
      answer(order, paid: false)
      come_back
      assert_match "Sorry but the payment has failed.", response.body
      assert_select "a[href='/orders/#{order.id}/make_payment']", "Click here to try again"
      refute order.reload.paid?
    end

    test "paid the wrong amount: not marked paid, the member told we'll be in touch" do
      stnz_pricing
      order = unpaid_order(level: "small")
      answer(order, amount: order.amount - 1)
      assert_no_difference(-> { ActionMailer::Base.deliveries.count { _1.to != ["ann@example.nz"] } }) { come_back }
      assert_match "for a different amount", response.body
      assert_select "a[href='mailto:admin@example.nz']"
      refute order.reload.paid?
    end

    test "an answer about something other than an order isn't found" do
      stnz_pricing
      @provider.answer = OnlinePayments::Result.new(reference: "ConferenceSubscription:1", paid: true, amount: 10, message: "")
      come_back
      assert_response :not_found
    end

    test "a donation's receipt and the products notice are sent when the order is paid" do
      nzffa_pricing
      settings("membership.name" => "Example Growers", "membership.charity_statement" => "A registered charity.")
      order = unpaid_order(level: "0-10", contribution: BigDecimal("50"))
      order.subscription.update!(contribution_is_donation: true)
      order.order_lines.create!(kind: "product", key: "product-#{@book.id}", particular: @book.name, quantity: 2,
                                unit_amount: 15, amount: 30)
      order.update!(amount: order.calculate_amount)
      answer(order.reload)
      come_back
      receipt, products = ActionMailer::Base.deliveries.find { _1.to == ["ann@example.nz"] && _1.cc },
                          ActionMailer::Base.deliveries.find { _1.subject.to_s.match?(/product/i) }
      assert receipt, "donation receipt"
      assert_equal ["admin@example.nz"], receipt.cc
      assert_match "50.00", receipt.body.to_s
      assert_match "A registered charity.", receipt.body.to_s
      assert products, "products notice"
      assert_match "Pruning guide", products.body.to_s
    end

    test "the marketplace's last step, when the site gives the listing address" do
      stnz_pricing
      settings("marketplace.member_group_ids" => @fft.id.to_s, "membership.marketplace_listing_path" => "/adverts/edit_company_listing")
      order = unpaid_order(level: "small", groups: [@fft.id])
      answer(order)
      come_back
      assert_select "a[href='/adverts/edit_company_listing']", "Please update your Farm Forestry Timbers Marketplace Listing"

      settings("membership.marketplace_listing_path" => "")
      order = unpaid_order(level: "small", groups: [@fft.id])
      answer(order)
      come_back
      assert_select "a[href='/adverts/edit_company_listing']", 0
      refute_match "One final step", response.body
    end

    test "the direct-credit details: the order's lines, and the account from Settings" do
      stnz_pricing
      settings("membership.bank_account" => "12 3456 7890123 00")
      @ann.update!(membership_id: 4321)
      order = unpaid_order(level: "small", groups: [@fft.id])
      sign_in
      get "/orders/#{order.id}/show_payment_info"
      assert_response :success
      assert_select "tr td b", order.order_lines.size + 1
      assert_select ".section p", "For Direct Crediting - Account No. 12 3456 7890123 00 - give your Membership ID and name for reference: 4321 Ann Smith"
      refute_match(/0145507/, response.body)

      settings("membership.bank_account" => "")
      get "/orders/#{order.id}/show_payment_info"
      assert_select ".section", 0, "no account: no direct-credit instructions"
    end

    test "without a chosen provider, no card payment is offered" do
      stnz_pricing
      OnlinePayments.gateway = nil
      order = unpaid_order(level: "small")
      sign_in
      get "/subscriptions/new"
      assert_select "input[value='Pay by credit card']", 0
      assert_select "input[value='Print and pay by direct credit']"
      get "/subscriptions"
      assert_select "a[href='/orders/#{order.id}/show_payment_info']", "How to pay by direct credit"
      get "/orders/#{order.id}/make_payment"
      assert_redirected_to "/orders/#{order.id}/show_payment_info"
    end
  end
end
