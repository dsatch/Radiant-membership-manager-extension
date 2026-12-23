require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # The membership parts of the reader extension's admin pages: the
  # reader's edit page and list, and the group page.
  class AdminReaderPagesTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages

    setup do
      travel_to Date.new(2026, 6, 15)
      @home = Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      stnz_pricing
      settings("membership.name" => "Example Growers", "membership.short_name" => "EG")
      admin_sign_in
      @sub = paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 2, 1),
                               level: "medium", groups: [@fft.id])
      @ann.update_columns(special_cases: "free", xero_id: "abc-123", phone: "07 123", mobile: "021 456", post_line2: "Box 5")
      @ann.update!(group_ids: [@members.id, @fft.id])
    end

    test "the reader's edit page has the membership fields, subscriptions and orders" do
      bo = RadiantReader::Reader.create!(forename: "Bo", surname: "Grower", email: "bo@example.nz", password: "Pinewood7",
                                         password_confirmation: "Pinewood7", post_line1: "1 Road", post_city: "Rotorua", postcode: "3010")
      theirs = Subscription.create!(reader: bo, begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), level: "medium")
      other = Order.create!(subscription: theirs, order_lines_attributes: [{ kind: "level", particular: "Medium", amount: 50 }])
      get "/admin/readers/#{@ann.id}/edit"
      assert_response :ok
      assert_select "form input[name='reader[special_cases]'][value=free]"
      assert_select "label[for=reader_disallow_renewal_mails]", "Disallow subscription renewal emails"
      assert_select "label[for=reader_membership_id]", "EG membership ID"
      assert_select "input#reader_membership_id[disabled][value='#{@ann.membership_id}']"
      assert_select "input#reader_xero_id[disabled][value=abc-123]"
      assert_select "form h1", "Subscriptions"
      assert_select "form table#subscriptions a[href='/admin/subscriptions/#{@sub.id}']"
      assert_select "form table#orders a[href='/admin/orders/#{@sub.order.id}']"
      assert_select "form table#orders a[href='/admin/orders/#{other.id}']", count: 0
      # The tables come before the timestamp and buttons, as before.
      body = response.body
      assert_operator body.index("table class=\"index\" id=\"orders\""), :<, body.index("name=\"commit\"")
    end

    test "saving the membership fields, without the member number" do
      number = @ann.membership_id
      put "/admin/readers/#{@ann.id}", params: { reader: { special_cases: "honorary", disallow_renewal_mails: "1" } }
      @ann.reload
      assert_equal ["honorary", true, number], [@ann.special_cases, @ann.disallow_renewal_mails, @ann.membership_id]
    end

    test "a new reader's page has no subscriptions or orders" do
      get "/admin/readers/new"
      assert_response :ok
      assert_select "input#reader_special_cases"
      assert_select "table#subscriptions", count: 0
    end

    test "the readers list has the ID and member number first" do
      get "/admin/readers"
      assert_equal ["ID", "EG ID"], css_select("table thead tr th").first(2).map { _1.text.strip }
      row = css_select("table tbody tr").find { _1.text.include?(@ann.email) }
      assert_equal [@ann.id.to_s, @ann.membership_id.to_s], row.css("td").first(2).map { _1.text.strip }
    end

    test "the group page lists its members and only the way to its pages" do
      open = Page.create!(title: "Open", slug: "open", breadcrumb: "Open", parent: @home, status_id: Status[:published].id)
      section = Page.create!(title: "Section", slug: "section", breadcrumb: "Section", parent: @home, status_id: Status[:published].id)
      secret = Page.create!(title: "Secret", slug: "secret", breadcrumb: "Secret", parent: section, status_id: Status[:published].id)
      deep = Page.create!(title: "Deep", slug: "deep", breadcrumb: "Deep", parent: open, status_id: Status[:published].id)
      RadiantReader::Permission.create!(group: @fft, permitted: secret)
      get "/admin/readers/groups/#{@fft.id}"
      assert_response :ok
      titles = css_select("#group_pages button, #group_pages span").map { _1.text.strip }
      assert_includes titles, "Secret"
      assert_includes titles, "Section"
      assert_not_includes titles, "Open"
      assert_select "#page_holder_#{deep.id}", count: 0
      assert_select "#group_people", count: 0
      assert_select "#footnotes", count: 0
      assert_select "table#orders thead th", "EG_id"
      assert_select "table#orders tbody tr", 1
      assert_select "table#orders td.nzffa_id", @ann.membership_id.to_s
      assert_select "table#orders td a[href='/admin/readers/#{@ann.id}/edit']", @ann.name
      assert css_select("table#orders td").any? { _1.inner_html.strip == "07 123<br>021 456" }, "a phone number to a line"
      assert_select "table#orders td a.group_link[href='/admin/readers/groups/#{@members.id}']"
      assert_select "style", /group_tag.farm-forestry-timbers/, "in a style element, not shown as text"
      assert_match(/\.group_tag\.farm-forestry-timbers \{ background-color/, response.body)

      get "/admin/readers/groups/#{@members.id}"
      assert_select "table#orders tbody tr", 1
      empty = group("Empty")
      get "/admin/readers/groups/#{empty.id}"
      assert_select "table#orders td", "No members"
    end
  end
end
