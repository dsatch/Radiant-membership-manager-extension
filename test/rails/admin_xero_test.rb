require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"
require_relative "../support/fake_xero"

module RadiantMembershipManager
  # Xero: the Readers → Xero page, signing in, sending orders as invoices,
  # the reader's contact, the payment sync and its weekly task, against a
  # stand-in for Xero (FakeXero).
  class AdminXeroTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages

    TEST_CREDENTIALS = { client_id: "test-client", client_secret: "test-secret" }.freeze

    setup do
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      @xero = FakeXero.new
      @old_factory, @old_source, @old_pause = XeroApi.client_factory, XeroApi.credentials_source, XeroInvoicing.pause_seconds
      XeroInvoicing.pause_seconds = 0
      XeroApi.client_factory = @xero.factory
      XeroApi.credentials_source = -> { TEST_CREDENTIALS }
      nzffa_pricing
      settings("membership.xero.payment_methods" => "1-1000 = Direct Debit\n1-1180 = Cheque")
      admin_sign_in
    end

    teardown do
      XeroApi.client_factory, XeroApi.credentials_source, XeroInvoicing.pause_seconds = @old_factory, @old_source, @old_pause
    end

    def connect(expires_at: 1.hour.from_now.to_i)
      XeroConnection.create!(tenant_id: "tenant-1", access_token: "access-0", refresh_token: "refresh-0", expires_at:)
    end

    def order_for_this_year(paid_on: nil)
      paid_subscription(begins_on: Date.current.beginning_of_year, expires_on: Date.current.end_of_year, paid_on:,
                        level: "0-10", groups: [@waikato.id]).order.reload
    end

    test "the page without credentials says what's needed" do
      XeroApi.credentials_source = -> {}
      get "/admin/readers/xero"
      assert_response :success
      assert_select "#xero_connection .error", /client id and secret aren't in the site's credentials.*\/admin\/readers\/xero\/callback/
    end

    test "the Xero submenu item" do
      get "/admin/readers/xero"
      assert_select "a[href='/admin/readers/xero']", "Xero"
    end

    test "signing in: off to Xero with a state, back with the tokens and the newest organisation" do
      get "/admin/readers/xero"
      assert_select "#xero_connection", /timed out.*Please re-authorize the MMS/m
      assert_select "#xero_connection a[href='/admin/readers/xero/connect']"

      get "/admin/readers/xero/connect"
      state = @xero.credentials[:state]
      assert_match(/\A\h{48}\z/, state)
      assert_redirected_to "https://login.xero.com/identity/connect/authorize?client_id=test-client&state=#{state}"
      assert_equal "http://www.example.com/admin/readers/xero/callback", @xero.credentials[:redirect_uri]
      assert_equal Xero::Sync::SCOPES, @xero.credentials[:scopes]

      get "/admin/readers/xero/callback", params: { code: "good-code", state: }
      assert_redirected_to "/admin/readers/xero"
      assert_equal "Connected to Xero.", flash[:notice]
      connection = XeroConnection.current
      assert_equal ["tenant-1", "access-1", "refresh-1"], [connection.tenant_id, connection.access_token, connection.refresh_token]
      assert_in_delta 1800.seconds.from_now.to_i, connection.expires_at, 5

      follow_redirect!
      assert_select "#xero_connection", /"All systems are go!"/

      # The state is used once.
      XeroConnection.delete_all
      get "/admin/readers/xero/callback", params: { code: "good-code", state: }
      assert_equal "Signing in to Xero failed: the sign-in didn't come from this page", flash[:error]
      assert_nil XeroConnection.current
    end

    test "what Xero said is wrong is shown, not its whole response" do
      error = ->(body) { XeroRuby::ApiError.new(code: 400, message: "Error message: the server returns an error", response_body: body) }
      validation = { "Elements" => [{ "ValidationErrors" => [{ "Message" => "Account code '9-9999' is not a valid code" }] }] }
      assert_equal "Account code '9-9999' is not a valid code", XeroApi.reason(error.(JSON.generate(validation)))
      assert_equal "Too many requests", XeroApi.reason(error.(JSON.generate("Detail" => "Too many requests")))
      assert_equal "Error message: the server returns an error", XeroApi.reason(error.("<html>bad gateway</html>"))
    end

    test "a sign-in that wasn't started here, or that Xero refused, says so and keeps no connection" do
      get "/admin/readers/xero/callback", params: { code: "good-code", state: "made-up" }
      assert_equal "Signing in to Xero failed: the sign-in didn't come from this page", flash[:error]

      get "/admin/readers/xero/connect"
      get "/admin/readers/xero/callback", params: { code: "good-code", state: "not-the-one-sent" }
      assert_match(/\ASigning in to Xero failed: state mismatch/, flash[:error])

      get "/admin/readers/xero/connect"
      get "/admin/readers/xero/callback", params: { error: "access_denied", error_description: "The user cancelled" }
      assert_equal "Signing in to Xero failed: The user cancelled", flash[:error]
      assert_nil XeroConnection.current
    end

    test "a run-out connection is renewed from its refresh token, or shown as timed out" do
      connect(expires_at: 1.minute.ago.to_i)
      get "/admin/readers/xero"
      assert_select "#xero_connection", /All systems are go/
      assert_equal [:refresh, "refresh-0"], @xero.calls.first
      assert_equal ["access-2", "refresh-2"], [XeroConnection.current.access_token, XeroConnection.current.refresh_token]

      XeroConnection.current.update!(expires_at: 1.minute.ago.to_i)
      @xero.refresh_fails = true
      get "/admin/readers/xero"
      assert_select "#xero_connection", /timed out/
    end

    test "a new order is sent to Xero as it's made, with the member's contact" do
      connect
      @ann.update_columns(phone: "07 123 4567")
      order = order_for_this_year
      invoice = @xero.invoices.fetch(order.xero_id)
      contact = @xero.created_contacts.first
      assert_equal ["Ann Smith", "ann@example.nz", "07 123 4567"], [contact.name, contact.email_address, contact.phones.first.phone_number]
      assert_equal contact.contact_id, @ann.reload.xero_id
      assert_equal [order.id.to_s, "Member ID #{@ann.membership_id}"], [invoice.invoice_number, invoice.reference]
      assert_equal order.created_at.to_date, invoice.date
      assert_equal order.calculate_amount, invoice.line_items.sum { _1.unit_amount * _1.quantity }
      assert_includes invoice.line_items.map(&:account_code), "4-1610"
      refute order.needs_xero_update

      # Their next order finds the contact they have.
      order_for_this_year
      assert_equal 1, @xero.created_contacts.size
    end

    test "an order that can't be sent is made anyway, and waits on the Xero page" do
      order = order_for_this_year
      assert_nil order.xero_id, "no connection"

      connect
      @xero.refuse = "Xero is down"
      order2 = order_for_this_year
      assert_nil order2.xero_id

      get "/admin/readers/xero"
      assert_equal [order.id, order2.id].map(&:to_s), css_select("#orders tbody td.name a").map(&:text)
      assert_select "form[action='/admin/readers/xero/send_orders'][method=post] button", "Sync orders to Xero"

      @xero.refuse = nil
      post "/admin/readers/xero/send_orders"
      assert_redirected_to "/admin/readers/xero"
      assert_equal "Synced 2 orders to Xero.", flash[:notice]
      assert [order, order2].all? { _1.reload.xero_id.present? }
      follow_redirect!
      assert_select "#orders tbody td", "There are currently no orders that are not synced to Xero"
    end

    test "a changed order's invoice is brought up to date" do
      connect
      order = order_for_this_year
      order.order_lines.create!(kind: "extra", particular: "Pruning guide", amount: 15, current_account_code: "4-1700")
      order.update_columns(needs_xero_update: true)
      post "/admin/readers/xero/send_orders"
      assert_includes @xero.calls, [:update_invoice, "tenant-1", order.xero_id]
      assert_includes @xero.invoices.fetch(order.xero_id).line_items.map(&:account_code), "4-1700"
      refute order.reload.needs_xero_update
    end

    test "orders before the invoices-since day aren't sent" do
      settings("membership.xero.invoices_since" => (Date.current + 1).iso8601)
      connect
      order = order_for_this_year
      assert_nil order.xero_id
      get "/admin/readers/xero"
      assert_select "#orders tbody td", "There are currently no orders that are not synced to Xero"
    end

    test "fetching a reader's contact from the reader page finds theirs by name and email" do
      connect
      @xero.contacts << XeroRuby::Accounting::Contact.new(contact_id: "other", name: "Ann Smith", email_address: "someone@example.nz")
      @xero.contacts << XeroRuby::Accounting::Contact.new(contact_id: "ann-contact", name: "ann smith ", email_address: "ANN@example.nz")
      get "/admin/readers/#{@ann.id}/edit"
      assert_select "a[href='/admin/readers/#{@ann.id}/xero_contact'][data-turbo-method=post]", "Fetch from Xero.."
      post "/admin/readers/#{@ann.id}/xero_contact"
      assert_redirected_to "/admin/readers/#{@ann.id}/edit"
      assert_equal "Xero contact ID fetched.", flash[:notice]
      assert_equal "ann-contact", @ann.reload.xero_id
      assert_empty @xero.created_contacts

      get "/admin/readers/#{@ann.id}/edit"
      assert_select "a", { text: "Fetch from Xero..", count: 0 }
    end

    test "the payment sync marks orders paid by their account's method, once fully paid" do
      connect
      direct, cheque, card, part_paid = Array.new(4) { order_for_this_year }
      already = order_for_this_year(paid_on: Date.current - 3)
      paid_on = Date.current - 1
      [[direct, "1-1000", paid_on], [cheque, "1-1180", paid_on], [card, "1-1220", paid_on], [part_paid, "1-1000", nil],
       [already, "1-1000", paid_on]].each_with_index do |(order, account_code, fully_paid_on), i|
        @xero.invoices.fetch(order.xero_id).fully_paid_on_date = fully_paid_on
        @xero.payments << { payment_id: "pay-#{i}", invoice_id: order.xero_id, account_code: }
      end
      @xero.payments << { payment_id: "pay-unknown", invoice_id: "not-an-order", account_code: "1-1000" }

      post "/admin/readers/xero/sync_payments"
      sync = XeroSync.first
      assert_redirected_to "/admin/readers/xero/#{sync.id}"
      assert_equal "Payment synchronisation finished: 5 payments matched orders.", flash[:notice]
      assert sync.completed_at
      assert_equal [["Direct Debit", paid_on], ["Cheque", paid_on], ["Credit Card", paid_on], [nil, nil]],
                   [direct, cheque, card, part_paid].map { _1.reload.then { |o| [o.payment_method, o.paid_on] } }
      assert_equal ["Cheque", Date.current - 3], [already.reload.payment_method, already.paid_on]
      assert_in_delta sync.created_at - 1.week, @xero.calls.find { _1.first == :get_payments }.last, 2

      follow_redirect!
      assert_select "a[href='https://go.xero.com/AccountsReceivable/View.aspx?InvoiceID=#{direct.xero_id}']"
      assert_select "a[href='https://go.xero.com/Bank/ViewTransaction.aspx?bankTransactionID=pay-0']"

      # The next looks from when this one started.
      post "/admin/readers/xero/sync_payments"
      assert_in_delta sync.created_at, @xero.calls.reverse.find { _1.first == :get_payments }.last, 1
      get "/admin/readers/xero"
      assert_equal 2, css_select("#xero_syncs tbody tr").size
      assert_select "form[action='/admin/readers/xero/sync_payments'] button", "New synchronisation"
    end

    test "a member whose payment comes from Xero gets their groups" do
      connect
      settings("membership.members_group_id" => @waikato.root.id.to_s)
      order = order_for_this_year
      @ann.update!(group_ids: [])
      # An old record with a gap in it.
      order.reader.update_columns(post_line1: nil)
      @xero.invoices.fetch(order.xero_id).fully_paid_on_date = Date.current
      @xero.payments << { payment_id: "pay-1", invoice_id: order.xero_id, account_code: "1-1000" }
      post "/admin/readers/xero/sync_payments"
      assert order.reload.paid?
      assert_equal [@waikato.root.id, @waikato.id].sort, order.reader.reload.group_ids.sort
    end

    test "so does one whose order costs nothing, but not before the subscription begins" do
      settings("membership.members_group_id" => @waikato.root.id.to_s)
      @ann.update!(group_ids: [])
      year = Date.current.year
      [[year + 1, []], [year, [@waikato.root.id, @waikato.id].sort]].each do |starts, groups|
        sub = Subscription.new(reader: @ann, begins_on: Date.new(starts, 1, 1), expires_on: Date.new(starts, 12, 31))
        sub.choices = { level: "0-10", groups: [@waikato.id] }
        sub.save!
        assert_equal "NoCharge", Order.create!(subscription: sub).payment_method
        assert_equal groups, @ann.reload.group_ids.sort, starts
      end
    end

    test "a sync Xero refuses says so and is left unfinished" do
      connect
      @xero.refuse = "rate limited"
      post "/admin/readers/xero/sync_payments"
      assert_redirected_to "/admin/readers/xero"
      assert_equal "The payment synchronisation stopped: rate limited", flash[:error]
      assert_nil XeroSync.first.completed_at

      XeroConnection.delete_all
      post "/admin/readers/xero/sync_payments"
      assert_equal "The payment synchronisation stopped: #{Xero::Sync::NO_CONNECTION}", flash[:error]
    end

    test "the weekly task runs the sync" do
      connect
      order = order_for_this_year
      @xero.invoices.fetch(order.xero_id).fully_paid_on_date = Date.current
      @xero.payments << { payment_id: "pay-1", invoice_id: order.xero_id, account_code: "1-1000" }
      Rails.application.load_tasks unless Rake::Task.task_defined?("radiant_membership_manager:xero:sync_payments")
      out, = capture_io { Rake::Task["radiant_membership_manager:xero:sync_payments"].execute }
      assert_equal "Synchronizing payments from Xero\nMatched 1 payments to orders\n", out
      assert_equal "Direct Debit", order.reload.payment_method
    end

    test "only administrators" do
      admin_sign_in("designer", admin: false)
      get "/admin/readers/xero"
      assert_redirected_to "/admin/pages"
      post "/admin/readers/xero/sync_payments"
      assert_empty XeroSync.all
    end
  end
end
