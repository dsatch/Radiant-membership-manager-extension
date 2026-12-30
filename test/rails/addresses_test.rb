require "rails/test_helper"
require "csv"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # Who has to give a postal address, and a magazine that's posted or
  # electronic (Dean, 31 December 2026).
  class AddressesTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages

    FULL = { post_line1: "2 Tree Road", post_city: "Taupo", postcode: "3330" }.freeze
    NONE = FULL.transform_values { nil }.freeze

    setup do
      travel_to Time.zone.local(2026, 6, 15, 12)
      nzffa_pricing # a posted magazine, for whoever wants it
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      @ann.update_columns(NONE)
    end

    def needed(who) = settings("membership.address_needed" => who)
    def electronic(pricing = "optional", **others)
      settings("membership.magazine.format" => "electronic", "membership.magazine.member_pricing" => pricing, "membership.magazine.member_price" => "12",
               "membership.magazine.member_account_code" => "1", **others)
    end
    def choices(**others) = { level: "0-10", group_ids: [@waikato.id.to_s], main_group_id: @waikato.id.to_s, receive_magazine: "0", **others }
    def posted_magazine = { receive_magazine: "1", magazine_tier: "new_zealand", magazine_copies: "1" }
    def buy(chosen, **others) = post("/subscriptions", params: { subscription: choices(**chosen), commit: "Print and pay by direct credit", **others })
    def member(magazine: nil, year: 2026)
      paid_subscription(begins_on: Date.new(year, 1, 1), expires_on: Date.new(year, 12, 31), paid_on: Date.new(year, 2, 1), level: "0-10",
                        main_group: @waikato.id, magazine:).tap { @ann.update_columns(NONE) }
    end
    def in_the_post = Magazine::Choice.new(tier: "new_zealand", copies: 1)
    def lines(sub) = sub.order.order_lines.map { [_1.key, _1.particular, _1.amount.to_i] }

    test "which organisations need one from everybody, and which only to post to" do
      ask = -> { RadiantMembershipManager.organisation.then { [_1.address_from_everyone?, _1.address_to_post_to?] } }
      assert_equal [false, true], ask.call, "the magazine's optional"
      settings("membership.magazine.member_pricing" => "tier")
      assert_equal [true, true], ask.call
      needed "never"
      assert_equal [false, false], ask.call
      needed "always"
      electronic
      assert_equal [true, false], ask.call
      needed "magazine"
      assert_equal [false, false], ask.call, "nothing's posted"
      settings("membership.features.magazine?" => "false")
      assert_equal [false, false], ask.call
      needed "always"
      assert_equal [true, false], ask.call, "with no magazine at all"
    end

    test "every member: asked for when they join, whatever the magazine" do
      settings("membership.features.magazine?" => "false")
      needed "always"
      sign_in
      get "/subscriptions/new"
      assert_redirected_to "/membership/join"
      follow_redirect!
      assert_select "label.required[for=reader_post_line1]"
      post "/membership/join", params: { reader: { post_line1: "" } }
      assert_response :unprocessable_entity
      post "/membership/join", params: { reader: FULL }
      assert_redirected_to "/subscriptions/new"
      needed "never"
      @ann.update_columns(NONE)
      get "/membership/join"
      assert_redirected_to "/subscriptions/new", "nothing to ask"
    end

    test "a magazine to choose: the subscription form asks, only when it's chosen" do
      sign_in
      get "/membership/join"
      assert_redirected_to "/subscriptions/new"
      follow_redirect!
      assert_select "#magazine_delivery #subscription_address label.required[for=reader_post_line1]"
      buy posted_magazine
      assert_response :ok
      assert_equal 0, @ann.subscriptions.count
      assert_match(/Postal address|can.t be blank/i, css_select("form.new_subscription").text)
      assert_select "#subscription_receive_magazine[checked]"
      assert_select "#subscription_magazine_tier_new_zealand[checked]"
      buy posted_magazine, reader: { post_line1: "2 Tree Road", email: "x@example.nz" }
      assert_select "#reader_post_line1[value='2 Tree Road']", 1, "what they typed is kept"
      assert_nil @ann.reload.post_line1
      buy posted_magazine.merge(contribute: "1", contribution_amount: "-5"), reader: FULL
      assert_select "#reader_post_line1[value='2 Tree Road']", 1, "kept when something else is wrong"
      buy posted_magazine, reader: FULL.merge(email: "x@example.nz")
      assert_response :redirect
      assert_equal ["2 Tree Road", "Taupo", "3330", "ann@example.nz"], @ann.reload.then { [_1.post_line1, _1.post_city, _1.postcode, _1.email] }
      assert_equal "new_zealand", @ann.subscriptions.sole.magazine_tier
      get "/subscriptions/new"
      assert_select "#subscription_address", 0
    end

    test "without the magazine, no address is needed" do
      sign_in
      buy({})
      assert_response :redirect
      assert_equal [nil, nil], [@ann.reload.post_line1, @ann.subscriptions.sole.magazine_tier]
    end

    test "never needed: the magazine can be posted without one" do
      needed "never"
      sign_in
      get "/subscriptions/new"
      assert_select "#subscription_address", 0
      buy posted_magazine
      assert_equal "new_zealand", @ann.subscriptions.sole.magazine_tier
    end

    test "adding the magazine to a running subscription asks for one" do
      member
      sign_in
      get "/subscriptions/modify"
      assert_select "#magazine_delivery #subscription_address"
      change = ->(chosen, **others) { put "/subscriptions/upgrade", params: { subscription: choices(**chosen, begins_on: "2026-06-15", expires_on: "2026-12-31"), commit: "Print and pay by direct credit", **others } }
      change.(posted_magazine)
      assert_response :ok
      assert_equal 1, @ann.subscriptions.count
      change.(posted_magazine, reader: FULL)
      assert_response :redirect
      assert_equal [2, "2 Tree Road"], [@ann.subscriptions.count, @ann.reload.post_line1]
    end

    test "renewing with payments on the website: the form asks a member who has none" do
      needed "always"
      member(year: 2025)
      sign_in
      get "/subscriptions/renew"
      assert_response :ok
      assert_select "form.new_subscription > #subscription_address", 1
      assert_select "#magazine_delivery #subscription_address", 0
      buy({ begins_on: "2026-01-01", expires_on: "2026-12-31" })
      assert_response :ok
      assert_equal 1, @ann.subscriptions.count
      buy({ begins_on: "2026-01-01", expires_on: "2026-12-31" }, reader: FULL)
      assert_equal [2, "Taupo"], [@ann.subscriptions.count, @ann.reload.post_city]
    end

    test "renewing next year's early asks the same way" do
      needed "always"
      travel_to Time.zone.local(2026, 11, 1, 12)
      member
      sign_in
      buy({ begins_on: "2027-01-01", expires_on: "2027-12-31" }, reader: FULL)
      assert_equal 2, @ann.subscriptions.count
    end

    test "renewing without payments on the website: one page asks for it and renews" do
      settings("membership.take_payments?" => "false")
      needed "always"
      member(year: 2025)
      sign_in
      get "/membership/renew"
      assert_select "#renew_form label.required[for=reader_post_line1]"
      post "/membership/renew", params: { year: "2026", reader: { post_line1: "2 Tree Road" } }
      assert_response :unprocessable_entity
      assert_select "#reader_post_line1[value='2 Tree Road']"
      assert_equal 1, @ann.subscriptions.count
      post "/membership/renew", params: { year: "2026", reader: FULL.merge(email: "x@example.nz") }
      assert_response :redirect
      assert_equal [2, "2 Tree Road", "ann@example.nz"], [@ann.subscriptions.count, @ann.reload.post_line1, @ann.email]
      2.times { post "/membership/renew", params: { year: "2026" } }
      assert_equal 2, @ann.subscriptions.count
    end

    test "renewing without payments on the website asks only those the magazine goes to" do
      settings("membership.take_payments?" => "false")
      member(year: 2025)
      sign_in
      get "/membership/renew"
      assert_select "#renew_form"
      assert_select "#reader_post_line1", 0
      Subscription.update_all(magazine_tier: "new_zealand")
      get "/membership/renew"
      assert_select "#reader_post_line1"
    end

    test "the office can renew everyone without one" do
      needed "always"
      settings("membership.take_payments?" => "false", "membership.own_member_numbers?" => "true")
      member(year: 2025)
      assert_difference(-> { @ann.subscriptions.count }, 1) { Enrolment.new(@ann.reload).renew(Subscription.last, year: 2026) }
    end

    test "a member who has none can save their other details, and one who has can't take it away" do
      needed "always"
      member
      ann = RadiantReader::Reader.find(@ann.id)
      assert ann.update(phone: "03 555 9999"), ann.errors.full_messages.to_sentence
      assert ann.update(FULL)
      assert_not ann.update(post_line1: "")
      needed "never"
      assert ann.update(post_line1: "")
      needed "magazine"
      ann.update_columns(FULL)
      assert ann.update(post_line1: ""), "they don't get the magazine"
      Subscription.update_all(magazine_tier: "new_zealand")
      ann.update_columns(FULL)
      assert_not ann.update(post_line1: ""), "they do now"
    end

    test "an electronic magazine: chosen, at one price, with nothing to deliver" do
      readers = group("Tree Grower readers")
      electronic("membership.magazine_group_id" => readers.id.to_s)
      sign_in
      get "/subscriptions/new"
      assert_response :ok
      assert_select "#subscription_receive_magazine"
      assert_select "#magazine_electronic", /is electronic/
      ["input[name='subscription[magazine_tier]']", "#subscription_magazine_copies", "#subscription_address"].each { assert_select _1, 0 }
      buy({ receive_magazine: "1", begins_on: "2026-01-01", expires_on: "2026-12-31" })
      sub = @ann.subscriptions.sole
      assert_equal ["electronic", 1], [sub.magazine_tier, sub.magazine_copies]
      assert_includes lines(sub), ["magazine-electronic", "NZ Tree Grower", 12]
      get "/subscriptions"
      assert_response :ok
      assert_match "Tree Grower", response.body
      assert_no_match(/cop(y|ies)/, css_select("#body").text)
      sub.order.update!(paid_on: Date.current, payment_method: "Cheque")
      assert_includes @ann.reload.group_ids, readers.id
    end

    test "an electronic magazine not chosen isn't charged for" do
      electronic
      sign_in
      buy({})
      sub = @ann.subscriptions.sole
      assert_nil sub.magazine_tier
      assert_empty lines(sub).select { _1.first.start_with?("magazine") }
    end

    test "an electronic magazine every member gets" do
      %w[flat tier].each do |pricing|
        electronic(pricing)
        reset!
        sign_in
        get "/subscriptions/new"
        assert_select "#magazine_electronic", /included with your subscription/
        assert_select "#subscription_receive_magazine", 0
        buy({ receive_magazine: nil, begins_on: "2026-01-01", expires_on: "2026-12-31" }.compact)
        sub = @ann.subscriptions.newest_first.first
        assert_equal "electronic", sub.magazine_tier, pricing
        assert_includes lines(sub), ["magazine", "NZ Tree Grower", 12]
        sub.destroy!
      end
    end

    test "changing between posted and electronic keeps what people chose" do
      settings("membership.take_payments?" => "false")
      member(magazine: in_the_post, year: 2025)
      electronic
      sub = Enrolment.new(@ann.reload).renew(Subscription.last, year: 2026)
      assert_includes lines(sub), ["magazine-electronic", "NZ Tree Grower", 12]
      settings("membership.magazine.format" => "posted", "membership.magazine.member_pricing" => "flat")
      assert_includes lines(Enrolment.new(@ann.reload).renew(sub, year: 2027)), ["magazine", "NZ Tree Grower", 12]
    end

    test "the report lists members with no address, where one's needed" do
      member
      bo = RadiantReader::Reader.create!(forename: "Bo", surname: "Friend", email: "bo@example.nz", password: "Pinewood7", password_confirmation: "Pinewood7")
      listed = lambda do
        get "/admin/reports/members_without_address"
        assert_response :ok
        assert_match(/members_without_an_address/, response.headers["Content-Disposition"])
        CSV.parse(response.body, headers: true).map { _1["email"] }
      end
      admin_sign_in
      get "/admin/reports"
      assert_select "a[href='/admin/reports/members_without_address']", "Members with no postal address"
      assert_empty listed.call, "the magazine isn't posted to her"
      Subscription.update_all(magazine_tier: "new_zealand")
      assert_equal ["ann@example.nz"], listed.call
      Subscription.update_all(magazine_tier: nil)
      needed "always"
      assert_equal ["ann@example.nz"], listed.call
      bo.group_ids = [@waikato.id]
      assert_equal %w[ann@example.nz bo@example.nz], listed.call.sort, "in a members' group without a subscription"
      @ann.update_columns(FULL)
      assert_equal ["bo@example.nz"], listed.call
      needed "never"
      get "/admin/reports/members_without_address"
      assert_response :not_found
      get "/admin/reports"
      assert_select "a[href='/admin/reports/members_without_address']", 0
    end

    test "an electronic magazine has no deliveries report" do
      admin_sign_in
      get "/admin/reports/deliveries"
      assert_response :ok
      electronic
      get "/admin/reports/deliveries"
      assert_response :not_found
    end

    test "re-applying the groups keeps a paid-up member in the magazine's group" do
      sub = member(magazine: in_the_post)
      sub.apply_groups!
      admin_sign_in
      post "/admin/subscriptions/reapply_subscription_groups"
      assert_response :ok
      assert_includes @ann.reload.group_ids, @tgm["new_zealand"].id
      electronic("membership.magazine_group_id" => (readers = group("Readers")).id.to_s)
      post "/admin/subscriptions/reapply_subscription_groups"
      ids = @ann.reload.group_ids
      assert_equal [true, false], [ids.include?(readers.id), ids.include?(@tgm["new_zealand"].id)]
    end

    test "the settings show their choices in words" do
      admin_sign_in
      get "/admin/reader_settings"
      assert_response :ok
      assert_match "Only to post them a magazine", response.body
      settings("membership.address_needed" => "always", "membership.magazine.format" => "electronic")
      get "/admin/reader_settings"
      ["From every member", "Electronic"].each { assert_match _1, response.body }
      assert_match(/be blank when the magazine is electronic/, css_select("#membership_setting_problems").text)
    end
  end
end
