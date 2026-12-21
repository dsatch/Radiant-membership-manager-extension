require "rails/test_helper"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # The pages after paying online, each the same as the old one, set up
  # like Specialty Timbers and like NZFFA, apart from what was decided
  # (see MemberPages.changes).
  class OrderPagesComparedTest < ActionDispatch::IntegrationTest
    include MemberPages

    setup { travel_to Date.new(2026, 6, 15) }

    def unpaid_order(**choices)
      paid_subscription(begins_on: Date.new(2026, 6, 15), expires_on: Date.new(2026, 12, 31), paid_on: nil, **choices).order
    end

    def come_back(order, paid: true)
      @provider.answer = OnlinePayments::Result.new(reference: "Order:#{order.id}", paid:, amount: order.amount, message: "")
      get "/orders/payment_finished", params: { sessionId: "s1" }
    end

    { stnz: ["small", {}], nzffa: ["0-10", {}] }.each do |site, (level, _)|
      test "#{site}: paid, with the marketplace step" do
        send(:"#{site}_pricing")
        settings("marketplace.member_group_ids" => @fft.id.to_s, "membership.marketplace_listing_path" => "/adverts/edit_company_listing")
        order = unpaid_order(level:, groups: [@fft.id])
        assert_same_page(*both_ways { come_back(order) })
        assert_select "a[href='/adverts/edit_company_listing']", "Please update your Farm Forestry Timbers Marketplace Listing"
      end

      test "#{site}: paid, not in the marketplace" do
        send(:"#{site}_pricing")
        order = unpaid_order(level:)
        assert_same_page(*both_ways { come_back(order) })
        assert_select "a", text: "Return to your account page"
      end

      test "#{site}: the payment failed" do
        send(:"#{site}_pricing")
        order = unpaid_order(level:)
        assert_same_page(*both_ways { come_back(order, paid: false) })
        assert_select "a", text: "Click here to try again"
      end
    end
  end
end
