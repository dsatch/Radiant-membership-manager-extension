require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"
require_relative "../support/ledger"

module RadiantMembershipManager
  # Orders and the accounting system: with none installed, and with one
  # that stands in for an accounting extension (Ledger).
  class AccountingTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages

    setup do
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      nzffa_pricing
    end
    teardown { Accounting.reset! }

    def new_order
      paid_subscription(begins_on: Date.current.beginning_of_year, expires_on: Date.current.end_of_year, paid_on: nil,
                        level: "0-10", groups: [@waikato.id]).order.reload
    end

    test "with none installed, orders stay here and the admin doesn't mention one" do
      refute Accounting.installed?
      refute Accounting.current.ready?
      order = new_order
      assert_nil order.accounts_id
      admin_sign_in
      ["/admin/readers", "/admin/readers/#{@ann.id}/edit", "/admin/reader_settings", "/admin/reader_settings/edit?section=membership",
       "/admin/orders", "/admin/orders/#{order.id}", "/admin/products"].each do |path|
        get path
        assert_response :ok, path
        assert_no_match(/xero(?!_account)/i, response.body, path)
        assert_no_match(/translation missing/i, response.body, path)
      end
      get "/admin/reader_settings/edit?section=membership"
      assert_select "[name=?]", "config[membership.subscription_groups.tracking_category]", 0
    end

    test "an accounting system is given each order as it's made, and an error doesn't stop the order" do
      Accounting.use(ledger = Ledger.new)
      order = new_order
      assert_equal [order.id], ledger.orders.map(&:id)
      ledger.fails = true
      assert new_order.persisted?
    end

    test "its settings are under its name, each with its description" do
      Accounting.use(Ledger.new)
      admin_sign_in
      get "/admin/reader_settings"
      assert_select "h4", "Ledger"
      get "/admin/reader_settings/edit?section=membership"
      assert_select "[name=?]", "config[membership.subscription_groups.tracking_category]"
      assert_select "input[name=?]", "config[site.title]"
      assert_select "textarea[name=?]", "config[site.host]"
    end

    test "a member whose order costs nothing gets their groups, but not before the subscription begins" do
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
  end
end
