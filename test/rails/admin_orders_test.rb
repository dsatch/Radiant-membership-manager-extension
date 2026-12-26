require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"
require_relative "../support/admin_compared"

module RadiantMembershipManager
  # The admin order pages: compared with the old ones, and what they do.
  class AdminOrdersTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages
    include AdminCompared

    setup do
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      stnz_pricing
      Radiant::Config["membership.features.levels?"] = "true"
      @year = Term.year(Date.current.year + 1)
      admin_sign_in
      @paid = paid_subscription(begins_on: Date.current.beginning_of_year, expires_on: Date.current.end_of_year,
                                paid_on: Date.current.beginning_of_year, level: "medium", groups: [@fft.id]).order
      @unpaid = paid_subscription(begins_on: @year.begins_on, expires_on: @year.expires_on, paid_on: nil, level: "small").order
      @refund = @unpaid.order_lines.create!(kind: "refund", particular: "Credit", amount: -12.5, is_refundable: false)
    end

    test "the pages match the old ones" do
      # The old pages use the computer's date, the new ones the site's: 10:00 UTC
      # is the same day from Hawaii to New Zealand.
      travel_to Time.current.change(hour: 10)
      { "list" => "/admin/orders", "reader's list" => "/admin/orders?reader_id=#{@ann.id}", "order" => "/admin/orders/#{@unpaid.id}",
        "edit" => "/admin/orders/#{@unpaid.id}/edit" }.each do |name, path|
        new, old = both_ways { admin_sign_in; get path }
        # The box to email a receipt is new (Dean, 26 December 2026).
        new[-1] = new.last.gsub(%r{ <input[^>]*name="email_receipt"[^>]*></input>| <label class="checkbox" for="email_receipt">Email a receipt</label>}, "")
        assert_equal 200, new.first, name
        assert_same_page new, old
      end
    end

    test "the list: newest first, with each order's remove link or why not" do
      @online = paid_subscription(begins_on: @year.begins_on, expires_on: @year.expires_on, paid_on: Date.current, level: "large").order
      @online.update_columns(payment_method: OrderPayment::ONLINE)
      get "/admin/orders"
      assert_equal [@online.id, @unpaid.id, @paid.id].map(&:to_s), css_select("#orders tbody td.name a").map(&:text)
      assert_match(/Not deletable/, css_select("#orders tbody tr:first-child td").last.text)
      assert_select "a[href='/admin/orders/#{@unpaid.id}'][data-turbo-method=delete]"
      assert_includes css_select("#orders tbody td").map { _1.text.strip }, "Not Paid"
      assert_select "a", { text: /new order/, count: 0 }

      other = RadiantReader::Reader.create!(forename: "Bo", surname: "Grower", email: "bo@example.nz", password: "Pinewood7",
                                            password_confirmation: "Pinewood7", post_line1: "1 Road", post_city: "Rotorua", postcode: "3010")
      get "/admin/orders?reader_id=#{other.id}"
      assert_select "#orders tbody td", "No orders"
    end

    test "an order's page shows its details and lines" do
      get "/admin/orders/#{@unpaid.id}"
      assert_select "h1", "Order #{@unpaid.id}"
      assert_select "a[href='/admin/subscriptions/#{@unpaid.subscription_id}']"
      assert_select "p", /Subscription:\s*small, Begins: #{@year.begins_on}, Expires: #{@year.expires_on}/
      assert_select "td", "$-12.50"
    end

    test "marking an order paid applies its groups and saves the lines entered" do
      # This year's, so its groups apply once paid.
      @unpaid = paid_subscription(begins_on: Date.current.beginning_of_year, expires_on: Date.current.end_of_year, paid_on: nil,
                                  level: "small").order
      @ann.update!(group_ids: [])
      get "/admin/orders/#{@unpaid.id}/edit"
      assert_select "input[name='order[order_lines_attributes][#{@unpaid.order_lines.size + 4}][kind]']"
      lines = @unpaid.order_lines.each_with_index.to_h { |line, i| [i.to_s, { id: line.id, kind: line.kind, particular: line.particular, amount: line.amount }] }
      lines["9"] = { id: "", kind: "", particular: "", amount: "" }
      lines["8"] = { id: "", kind: "product", particular: "Field day", amount: "15" }
      before = @unpaid.order_lines.sum(:amount)
      put "/admin/orders/#{@unpaid.id}", params: { order: { payment_method: "Cheque", paid_on: Date.current.iso8601, details: "Cheque 123",
                                                             order_lines_attributes: lines } }
      assert_redirected_to "/admin/orders/#{@unpaid.id}"
      assert_equal "Order updated", flash[:notice]
      @unpaid.reload
      assert_equal [Date.current, "Cheque", "Cheque 123"], [@unpaid.paid_on, @unpaid.payment_method, @unpaid.details]
      assert_equal before + 15, @unpaid.amount
      assert_equal 1, @unpaid.order_lines.where(particular: "Field day").count
      assert_includes @ann.reload.group_ids, @members.id
    end

    test "a refused order is shown again with its errors" do
      put "/admin/orders/#{@unpaid.id}", params: { order: { payment_method: "", paid_on: Date.current.iso8601 } }
      assert_response :unprocessable_entity
      assert_select "form[action='/admin/orders/#{@unpaid.id}']"
      assert_nil @unpaid.reload.paid_on
    end

    test "deleting an order deletes its subscription; one paid online can't be deleted" do
      sub_id = @unpaid.subscription_id
      delete "/admin/orders/#{@unpaid.id}", headers: { "HTTP_REFERER" => "/admin/orders" }
      assert_redirected_to "/admin/orders"
      assert_equal "Order #{@unpaid.id} deleted", flash[:notice]
      assert_not Order.unscoped.exists?(@unpaid.id)
      assert_not Subscription.exists?(sub_id)

      @paid.update_columns(payment_method: OrderPayment::ONLINE)
      delete "/admin/orders/#{@paid.id}"
      assert_equal "You cannot delete an order that has been paid online", flash[:error]
      assert Order.unscoped.exists?(@paid.id)
    end

    test "the subscription pages reach the orders" do
      get "/admin/subscriptions/#{@unpaid.subscription_id}"
      assert_select "a[href='/admin/orders/#{@unpaid.id}/edit']", "mark as paid"
      assert_select "a[href='/admin/orders/#{@unpaid.id}']"
    end

    test "only administrators, no new-order page, and it's in the Readers tab" do
      get "/admin/readers"
      assert_equal ["/admin/subscriptions", "/admin/orders", "/admin/products", "/admin/subscriptions/batches_to_print"],
                   css_select("a").map { _1["href"] } & ["/admin/subscriptions", "/admin/orders", "/admin/products", "/admin/subscriptions/batches_to_print"]
      get "/admin/orders/new"
      assert_not_equal 200, response.status
      get "/admin/logout"
      admin_sign_in("designer", admin: false)
      get "/admin/orders"
      assert_redirected_to "/admin/pages"
    end
  end
end

module RadiantMembershipManager
  # Marking an order paid sends its donation receipt, once, as before.
  class AdminOrderReceiptTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages

    setup do
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      nzffa_pricing
      settings("membership.name" => "Example Growers", "membership.charity_statement" => "A registered charity.",
               "membership.back_office_emails" => "office@example.nz", "membership.contact_email" => "admin@example.nz")
      admin_sign_in
    end

    test "marking an order paid sends its donation receipt, and saving it again doesn't" do
      sub = paid_subscription(begins_on: Date.current.beginning_of_year, expires_on: Date.current.end_of_year, paid_on: nil,
                              level: "0-10", contribution: BigDecimal("50"))
      sub.update!(contribution_is_donation: true)
      order = sub.order
      ActionMailer::Base.deliveries.clear
      put "/admin/orders/#{order.id}", params: { order: { payment_method: "Cheque", paid_on: Date.current.iso8601 } }
      assert_redirected_to "/admin/orders/#{order.id}"
      receipts = ActionMailer::Base.deliveries.select { _1.to == ["ann@example.nz"] }
      assert_equal 1, receipts.size, "donation receipt"
      assert_match "50.00", receipts.first.body.to_s

      put "/admin/orders/#{order.id}", params: { order: { payment_method: "Cheque", paid_on: Date.current.iso8601, details: "again" } }
      assert_equal 1, ActionMailer::Base.deliveries.count { _1.to == ["ann@example.nz"] }, "no second receipt"
    end
  end
end
