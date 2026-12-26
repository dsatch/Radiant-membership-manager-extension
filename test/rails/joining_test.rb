require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # Becoming a member and renewing, with payments on the website or not,
  # and approval needed or not (Dean, 26 December 2026).
  class JoiningTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages

    setup do
      # Mid-year, when there's some of the year to charge for.
      travel_to Time.zone.local(2026, 6, 15, 12)
      stnz_pricing
      @past = group("Past members")
      settings("membership.features.levels?" => "false", "membership.past_members_group_id" => @past.id.to_s,
               "membership.back_office_emails" => "office@example.nz", "membership.rules_path" => "/rules")
      LevelRecord.where(kind: "add_on").delete_all
      LevelRecord.where.not(key: "small").delete_all
      @ann.groups << @non_members
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
    end

    def ways(payments:, approval:, price: nil)
      settings("membership.take_payments?" => payments.to_s, "membership.new_members_need_approval?" => approval.to_s)
      LevelRecord.update_all(annual_price: price) if price
    end

    def mails = ActionMailer::Base.deliveries
    def join(reason: "I grow trees", agreed: "1", **others)
      post "/membership/join", params: { reader: { phone: "03 555 1234" }, membership_application: { reason:, agreed_to_rules: agreed }, **others }
    end
    def link(mail) = Nokogiri::HTML(mail.body.decoded).css("a").first["href"]
    def account_says(state, text)
      get "/account"
      assert_select ".joining.#{state}", 1
      assert_select ".joining", text
    end

    test "payments, no approval: straight to choosing a subscription" do
      ways(payments: true, approval: false)
      sign_in
      get "/account"
      assert_select ".joining.apply a[href='/membership/join']", "Become a member"
      get "/membership/join"
      assert_redirected_to "/subscriptions/new"
      follow_redirect!
      assert_response :ok
    end

    test "payments, no approval: an address the magazine needs is asked for first" do
      ways(payments: true, approval: false)
      settings("membership.features.magazine?" => "true", "membership.magazine.member_price" => "50", "membership.magazine.member_account_code" => "1")
      @ann.update_columns(post_line1: nil)
      sign_in
      get "/subscriptions/new"
      assert_redirected_to "/membership/join"
      follow_redirect!
      assert_response :ok
      assert_select "label.required[for=reader_post_line1]"
      assert_select "#membership_application_reason", 0
      post "/membership/join", params: { reader: { post_line1: "" } }
      assert_response :unprocessable_entity
      post "/membership/join", params: { reader: { post_line1: "2 Tree Road", email: "x@example.nz" } }
      assert_redirected_to "/subscriptions/new"
      assert_equal ["2 Tree Road", "ann@example.nz"], [@ann.reload.post_line1, @ann.email]
    end

    test "nobody joins before confirming their address, or without signing in" do
      ways(payments: false, approval: true)
      get "/membership/join"
      assert_redirected_to "http://www.example.com/account/login"
      sign_in
      @ann.update_columns(activated_at: nil)
      get "/membership/join"
      assert_redirected_to "/account"
      join
      assert_equal 0, MembershipApplication.count
    end

    test "applying: the form's checks, the office's email, and where they've got to" do
      ways(payments: false, approval: true, price: 0)
      sign_in
      get "/membership/join"
      assert_select "h2", "Apply to become a member"
      assert_select "a[href='/rules']", "membership rules"
      join(reason: " ", agreed: "0")
      assert_response :unprocessable_entity
      assert_match "Please check the form", response.body
      assert_match "tell us why", response.body
      assert_match "agree to the membership rules", response.body
      assert_equal "07 123 4567", @ann.reload.phone
      mails.clear
      assert_difference(-> { MembershipApplication.count }, 1) { 2.times { join } }
      assert_equal "03 555 1234", @ann.reload.phone
      mail = mails.sole
      assert_equal [["office@example.nz"], "Ann Smith has applied to join STNZ"], [mail.to, mail.subject]
      application = MembershipApplication.last
      ["ann@example.nz", "I grow trees", "https://trees.example.com/admin/readers/applications/#{application.id}"].each { |text| assert_includes mail.body.decoded, text }
      account_says :applied, /being reviewed/
      assert_equal 0, @ann.subscriptions.count
      get "/subscriptions/new"
      assert_response :redirect
    end

    test "approving a free membership makes them a member at once" do
      ways(payments: false, approval: true, price: 0)
      sign_in
      join
      reset!
      admin_sign_in
      get "/admin/readers/applications"
      assert_select "#pending_applications a", "Ann Smith"
      application = MembershipApplication.last
      get "/admin/readers/applications/#{application.id}"
      assert_select "input[name=amount][value='0.00']"
      mails.clear
      2.times { post "/admin/readers/applications/#{application.id}/approve", params: { amount: "0.00" } }
      assert_equal 1, @ann.subscriptions.count
      assert_equal [@members.id], @ann.reload.group_ids
      sub = @ann.subscriptions.last
      assert_equal [Date.current, Date.current.end_of_year, true], [sub.begins_on, sub.expires_on, sub.paid?]
      assert_equal ["Your STNZ membership application is approved"], mails.map(&:subject), "no receipt for nothing"
      assert_match "You're now a member", mails.last.body.decoded.gsub("&#39;", "'")
      assert_equal ["Admin", true], [application.reload.decided_by.name, application.approved]
      get "/admin/readers/applications"
      assert_select "#decided_applications td", "Admin"
      reset!
      sign_in
      get "/account"
      assert_select ".joining", 0
    end

    test "approving with a fee sends an invoice, and they join when it's marked paid" do
      ways(payments: false, approval: true, price: 100)
      sign_in
      join
      reset!
      admin_sign_in
      application = MembershipApplication.last
      post "/admin/readers/applications/#{application.id}/approve", params: { amount: "lots" }
      assert_response :unprocessable_entity
      mails.clear
      post "/admin/readers/applications/#{application.id}/approve", params: { amount: "$40.50" }
      sub = @ann.subscriptions.last
      assert_equal [40.5, false, "4-1400"], [sub.order.amount, sub.paid?, sub.order.order_lines.sole.current_account_code]
      assert_equal [@non_members.id], @ann.reload.group_ids
      url = link(mails.sole)
      get "/admin/orders/#{sub.order.id}/edit"
      assert_select "input[type=checkbox][name=email_receipt][checked]"
      reset!
      # The invoice's link signs them in; one that's no longer good asks them to.
      get URI(url).request_uri
      assert_select ".price", "$40.50"
      account_says :invoice, /\$40\.50/
      reset!
      @ann.reload.reset_perishable_token!
      get URI(url).request_uri
      assert_redirected_to "http://www.example.com/account/login"
      sign_in
      assert_equal URI(url).path, URI(response.location).path
      follow_redirect!
      assert_select ".price", "$40.50"
      reset!
      admin_sign_in
      mails.clear
      put "/admin/orders/#{sub.order.id}", params: { order: { payment_method: "Cheque", paid_on: Date.current.to_s }, email_receipt: "1" }
      assert_equal [@members.id], @ann.reload.group_ids
      assert_equal ["Your STNZ receipt"], mails.map(&:subject)
      assert_match "$40.50", mails.last.body.decoded
      put "/admin/orders/#{sub.order.id}", params: { order: { payment_method: "Cheque", paid_on: Date.current.to_s }, email_receipt: "1" }
      assert_equal 1, mails.size, "once"
    end

    test "late in the year, someone paying joins for next year too" do
      ways(payments: false, approval: false, price: 100)
      { [6, 1] => [2026, 50], [11, 20] => [2027, 100] }.each do |(month, day), (year, price)|
        sub = travel_to(Time.zone.local(2026, month, day, 12)) { Enrolment.new(@ann).join }
        assert_equal [Date.new(year, 12, 31), price], [sub.expires_on, sub.order.amount]
      end
      ways(payments: false, approval: false, price: 0)
      sub = travel_to(Time.zone.local(2026, 11, 20, 12)) { Enrolment.new(@ann).join }
      assert_equal Date.new(2026, 12, 31), sub.expires_on
    end

    test "no receipt when it isn't ticked, or there's no address" do
      ways(payments: false, approval: false, price: 100)
      admin_sign_in
      [["0", "ann@example.nz"], ["1", "123@none.example.nz"]].each do |tick, email|
        settings("membership.placeholder_email_domain" => "none.example.nz")
        @ann.update_columns(email:)
        order = Enrolment.new(@ann).join.order
        mails.clear
        put "/admin/orders/#{order.id}", params: { order: { payment_method: "Cheque", paid_on: Date.current.to_s }, email_receipt: tick }
        assert order.reload.paid?
        assert_empty mails
      end
    end

    test "approving where payments are taken: they choose and pay" do
      ways(payments: true, approval: true)
      sign_in
      get "/subscriptions/new"
      assert_redirected_to "/membership/join"
      post "/subscriptions", params: { subscription: { level: "small" }, commit: "Print and pay by direct credit" }
      assert_equal 0, @ann.subscriptions.count, "not before approval"
      join
      application = MembershipApplication.last
      reset!
      admin_sign_in
      mails.clear
      post "/admin/readers/applications/#{application.id}/approve"
      assert_equal 0, @ann.subscriptions.count
      url = link(mails.sole)
      reset!
      get URI(url).request_uri
      assert_redirected_to "/subscriptions/new"
      account_says :approved, /Choose your subscription and pay/
      post "/subscriptions", params: { subscription: { level: "small" }, commit: "Print and pay by direct credit" }
      assert_equal 1, @ann.subscriptions.count
      account_says :invoice, /to pay/
    end

    test "declining, with a reason, and applying again" do
      ways(payments: false, approval: true, price: 0)
      sign_in
      join
      application = MembershipApplication.last
      reset!
      admin_sign_in
      mails.clear
      post "/admin/readers/applications/#{application.id}/decline", params: { decline_reason: "Members need <trees>." }
      assert_match "Members need &lt;trees&gt;.", mails.sole.body.decoded
      assert_equal [@non_members.id], @ann.reload.group_ids
      reset!
      sign_in
      account_says :apply, /Become a member/
      join
      assert_equal 2, MembershipApplication.count
    end

    test "no payments or approval: the form makes the subscription" do
      ways(payments: false, approval: false, price: 0)
      sign_in
      get "/membership/join"
      assert_select "#membership_application_reason", 0
      post "/membership/join", params: { reader: {}, membership_application: { agreed_to_rules: "0" } }
      assert_response :unprocessable_entity
      2.times { post "/membership/join", params: { reader: {}, membership_application: { agreed_to_rules: "1" } } }
      assert_equal 1, @ann.subscriptions.count
      assert_equal [@members.id], @ann.reload.group_ids
      get "/subscriptions"
      assert_response :ok
      assert_select "a[href='/subscriptions/renew']", 0
    end

    test "no payments or approval, with a fee and levels: an invoice for the level chosen" do
      ways(payments: false, approval: false)
      settings("membership.features.levels?" => "true")
      level("large", "large", 200, position: 3)
      sign_in
      get "/membership/join"
      assert_select "input[type=radio][name='membership_application[level]']", 2
      post "/membership/join", params: { reader: {}, membership_application: { agreed_to_rules: "1", level: "huge" } }
      assert_response :unprocessable_entity
      mails.clear
      post "/membership/join", params: { reader: {}, membership_application: { agreed_to_rules: "1", level: "large" } }
      assert_equal "large", @ann.subscriptions.last.level
      refute @ann.subscriptions.last.paid?
      assert_equal ["Your STNZ membership invoice"], mails.map(&:subject)
      get "/subscriptions"
      assert_select "a[href=?]", "/subscriptions/print?id=#{@ann.subscriptions.last.id}", "View your invoice"
      get "/orders/#{@ann.subscriptions.last.order.id}/make_payment"
      assert_response :redirect
      assert_nil @provider.started, "no card payment"
    end

    # Renewing.

    def member(reader = @ann, year: Date.current.year - 1, price: 0)
      sub = Subscription.create!(reader:, begins_on: Date.new(year, 1, 1), expires_on: Date.new(year, 12, 31))
      order = Order.new(subscription: sub)
      order.order_lines.build(kind: "level", particular: "Membership", amount: price)
      order.update!(paid_on: Date.new(year, 1, 5), payment_method: "Cheque")
      sub
    end

    def other(name, email)
      RadiantReader::Reader.create!(forename: name, surname: "Grower", email:, password: "Pinewood7", password_confirmation: "Pinewood7", activated_at: 1.year.ago)
    end

    test "the renewal email's link renews once, from a button" do
      ways(payments: false, approval: true, price: 0)
      member
      year = Date.current.year
      result = Renewals.new(year).email
      assert_equal [@ann], result.done
      url = link(mails.last)
      assert_no_difference(-> { Subscription.count }) { get URI(url).request_uri }
      assert_select "#renew_form button, #renew_form input[type=submit]"
      assert_difference(-> { Subscription.count }, 1) { 2.times { post "/membership/renew", params: { year: } } }
      sub = @ann.subscriptions.last
      assert_equal [Date.new(year, 1, 1), Date.new(year, 12, 31), true], [sub.begins_on, sub.expires_on, sub.paid?]
      assert_includes @ann.reload.group_ids, @members.id
      get "/membership/renew"
      assert_redirected_to "/account"
    end

    test "renewing with a fee shows the invoice and emails it" do
      ways(payments: false, approval: false, price: 100)
      member(price: 100)
      sign_in
      account_says :renew, /Renew your membership/
      mails.clear
      post "/membership/renew", params: { year: Date.current.year }
      sub = @ann.subscriptions.last
      assert_redirected_to "/subscriptions/print?id=#{sub.id}"
      assert_equal [100, false], [sub.order.amount, sub.paid?]
      assert_includes link(mails.sole), "id=#{sub.id}"
      get "/membership/renew"
      assert_redirected_to "/subscriptions/print?id=#{sub.id}"
    end

    test "renewing for next year, from July" do
      ways(payments: false, approval: false, price: 0)
      member(year: 2026)
      sign_in
      get "/membership/renew"
      assert_redirected_to "/account"
      travel_to Time.zone.local(2026, 12, 1, 12)
      sign_in
      get "/membership/renew"
      assert_select "h2", "Renew your membership for 2027"
      assert_difference(-> { Subscription.count }, 1) { 2.times { post "/membership/renew", params: { year: 2027 } } }
      assert_equal Date.new(2027, 1, 1), @ann.subscriptions.last.begins_on
    end

    test "someone who has missed a year, or resigned, joins again" do
      ways(payments: false, approval: true, price: 0)
      member(year: Date.current.year - 2)
      sign_in
      account_says :apply, /Become a member/
      get "/membership/renew"
      assert_redirected_to "/membership/join"
      resigned = group("Resigned")
      settings("membership.resigned_group_id" => resigned.id.to_s)
      member
      @ann.groups << resigned
      account_says :apply, /Become a member/
    end

    test "with payments, renewing is on the subscription pages, without new approval" do
      ways(payments: true, approval: true)
      member
      sign_in
      get "/membership/renew"
      assert_redirected_to "/subscriptions/renew"
      follow_redirect!
      assert_response :ok
      get "/membership/join"
      assert_redirected_to "/membership/renew"
    end

    test "renewing everyone from the admin" do
      ways(payments: false, approval: true, price: 100)
      settings("membership.placeholder_email_domain" => "none.example.nz")
      resigned = group("Resigned")
      settings("membership.resigned_group_id" => resigned.id.to_s)
      bo, cy, di, ed = other("Bo", "123@none.example.nz"), other("Cy", "cy@example.nz"), other("Di", "di@example.nz"), other("Ed", "ed@example.nz")
      year = Date.current.year
      [@ann, bo, cy, di].each { member(_1) }
      ed.update!(disallow_renewal_mails: true)
      member(ed)
      cy.groups << resigned
      member(di, year:)
      admin_sign_in
      get "/admin/subscriptions"
      assert_select "#renewal_buttons a", 2
      get "/admin/subscriptions/renewals/#{year}"
      assert_select "#renewal_names", "Ann Smith"
      assert_equal ["Bo Grower", "Ed Grower"], css_select("#by_post a").map(&:text)
      mails.clear
      post "/admin/subscriptions/renewals/#{year}/email"
      assert_equal [["ann@example.nz"]], mails.map(&:to)
      get "/admin/subscriptions/renewals/#{year}?everyone=1"
      assert_select "#renewal_names", "Ann Smith, Bo Grower, and Ed Grower"
      mails.clear
      assert_difference(-> { Subscription.count }, 3) { 2.times { post "/admin/subscriptions/renewals/#{year}/renew" } }
      assert_equal %w[ann@example.nz ed@example.nz], mails.flat_map(&:to).sort
      follow_redirect!
      assert_select "#nobody_due"
      assert_equal ["Bo Grower"], css_select("#to_print a").map(&:text)
      get "/admin/subscriptions/renewals/2001"
      assert_response :not_found
    rescue ActiveRecord::RecordNotFound
      pass
    end

    test "with payments, there are no renewal buttons, and only administrators see these pages" do
      ways(payments: true, approval: false)
      year = Date.current.year
      ["/admin/readers/applications", "/admin/subscriptions/renewals/#{year}"].each do |path|
        get path
        assert_response :redirect
      end
      admin_sign_in
      get "/admin/subscriptions"
      assert_select "#renewal_buttons", 0
      get "/admin/subscriptions/renewals/#{year}"
      assert_redirected_to "/admin/subscriptions"
      get "/admin/readers/applications"
      assert_select "#approval_off"
      reset!
      admin_sign_in("designer", admin: false)
      get "/admin/readers/applications"
      assert_response :redirect
    end
  end
end
