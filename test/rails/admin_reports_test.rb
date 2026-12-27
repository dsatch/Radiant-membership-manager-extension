require "rails/test_helper"
require "csv"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # The admin reports page and its downloads, from real records. (Each
  # report's rules are tested on their own, against the old code's.)
  class AdminReportsTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages

    setup do
      travel_to Date.new(2026, 6, 15)
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      nzffa_pricing
      settings("membership.name" => "Example Growers", "membership.short_name" => "EG")
      admin_sign_in
      year = { begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31) }
      @sub = paid_subscription(**year, paid_on: Date.new(2026, 2, 1), level: "0-10", main_group: @waikato.id,
                                       groups: [@fft.id], magazine: Magazine::Choice.new(tier: "new_zealand", copies: 2))
      @ann.update!(group_ids: [@members.id, @waikato.id, @fft.id])
      @order = @sub.order
      @bo = RadiantReader::Reader.create!(forename: "Bo", surname: "Grower", email: "bo@example.nz", password: "Pinewood7",
                                          password_confirmation: "Pinewood7", post_line1: "1 Road", post_city: "Rotorua",
                                          postcode: "3010", disallow_renewal_mails: true)
      @lapsed = Subscription.new(reader: @bo, begins_on: Date.new(2025, 1, 1), expires_on: Date.new(2025, 12, 31))
      @lapsed.choices = { level: "0-10", main_group: @northland.id }
      @lapsed.save!
      Order.create!(subscription: @lapsed, amount: 81, paid_on: Date.new(2025, 1, 5), payment_method: "Cheque")
      @bo.update!(group_ids: [@members.id])
    end

    def download(path)
      get path
      assert_response :ok
      assert_equal "text/csv", response.media_type
      [response.headers["Content-Disposition"][/filename="([^"]+)"/, 1], CSV.parse(response.body)]
    end

    test "the page links the reports the settings allow, and counts active subscriptions by main group" do
      get "/admin/reports"
      assert_select "h1", "Reports"
      links = css_select("ul li a").map { [_1.text, _1["href"]] }
      assert_includes links, ["NZ Tree Grower Deliveries Report", "/admin/reports/deliveries"]
      assert_includes links, ["Readers who never had a subscription but have member only groups", "/admin/reports/past_members_no_subscription"]
      assert_not links.any? { _2.end_with?("national_newsletter_members_selection") }
      assert_select "h1", "Active subscriptions by main group"
      assert_equal ["Waikato: 1"], css_select("li").map { _1.text.strip }.grep(/:\s*\d/)

      settings("membership.features.magazine?" => "false", "membership.features.main_group?" => "false",
               "membership.reports.newsletter_group_id" => @fft.id.to_s, "membership.reports.newsletter_target_group_ids" => @members.id.to_s)
      get "/admin/reports"
      hrefs = css_select("ul li a").map { _1["href"] }
      assert_not_includes hrefs, "/admin/reports/deliveries"
      assert_includes hrefs, "/admin/reports/national_newsletter_members_selection"
      assert_select "h1", { text: "Active subscriptions by main group", count: 0 }
      get "/admin/reports/deliveries"
      assert_response :not_found
    end

    test "payments and allocations list paid orders" do
      name, rows = download("/admin/reports/payments")
      assert_equal "eg_payments_2026-06-15.csv", name
      assert_equal ["nzffa_membership", *Payments::COLUMNS], rows.first
      assert_equal [[@ann.membership_id.to_s, @sub.id.to_s, @order.id.to_s], [@bo.membership_id.to_s, @lapsed.id.to_s, @lapsed.order.id.to_s]],
                   rows.drop(1).map { _1[0, 3] }
      name, rows = download("/admin/reports/allocations")
      assert_equal "eg_allocations_2026-06-15.csv", name
      assert_equal @order.order_lines.count, rows.count { _1[2] == @order.id.to_s }
      assert_includes rows.map { _1[9] }, "2026-01-01"
    end

    test "the members reports" do
      name, rows = download("/admin/reports/members")
      assert_equal "eg_members_2026-06-15.csv", name
      ann = rows.find { _1[0] == @ann.id.to_s }
      assert_includes ann, "member"
      assert_includes ann, @waikato.id.to_s
      assert_includes rows.find { _1[0] == @bo.id.to_s }, "non-renewed member"

      _, rows = download("/admin/reports/members_w_subscription_renewal_optout")
      assert_equal [@bo.id.to_s], rows.drop(1).map(&:first)
      assert_not_includes rows.first, "disallow_renewal_mails"
    end

    test "deliveries, expiries and past members" do
      # Unpaid, so not active: no delivery.
      unpaid = Subscription.new(reader: @bo, begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31))
      unpaid.choices = { level: "0-10", magazine: Magazine::Choice.new(tier: "new_zealand", copies: 1) }
      unpaid.save!
      Order.create!(subscription: unpaid, order_lines_attributes: [{ kind: "level", particular: "0 - 10ha", amount: 81 }])
      assert_nil unpaid.order.reload.paid_on
      _, rows = download("/admin/reports/deliveries")
      assert_equal 2, rows.size
      assert_equal [@ann.id.to_s, "2"], [rows[1][0], rows[1][rows.first.index("num_copies")]]

      _, rows = download("/admin/reports/expiries")
      assert_equal [[@bo.id.to_s, "2025-12-31"]], rows.drop(1).map { [_1[0], _1[2]] }

      _, rows = download("/admin/reports/past_members_no_subscription")
      # As before, the expiry of the reader's last subscription, paid or not.
      assert_equal [[@bo.id.to_s, "2026-12-31", @members.id.to_s]], rows.drop(1).map { [_1[0], _1[4], _1[5]] }
    end

    test "the newsletter selection" do
      settings("membership.reports.newsletter_group_id" => @fft.id.to_s, "membership.reports.newsletter_target_group_ids" => @waikato.id.to_s)
      name, rows = download("/admin/reports/national_newsletter_members_selection")
      assert_equal "eg_newsletter_selection_2026-06-15.csv", name
      assert_equal [[@ann.id.to_s, @ann.email]], rows.drop(1).map { [_1[0], _1[4]] }
    end

    test "only administrators, and it's in the Readers tab after Products" do
      get "/admin/readers"
      hrefs = css_select("a").map { _1["href"] } & ["/admin/products", "/admin/reports", "/admin/subscriptions/batches_to_print"]
      assert_equal ["/admin/products", "/admin/reports", "/admin/subscriptions/batches_to_print"], hrefs
      get "/admin/logout"
      admin_sign_in("designer", admin: false)
      get "/admin/reports/payments"
      assert_redirected_to "/admin/pages"
    end
  end
end
