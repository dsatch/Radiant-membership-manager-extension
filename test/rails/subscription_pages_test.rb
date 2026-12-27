require "rails/test_helper"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # The member's subscription pages: what they show, quote and save.
  class SubscriptionPagesTest < ActionDispatch::IntegrationTest
    include MemberPages

    TODAY = Date.new(2026, 6, 15)

    setup { travel_to TODAY }

    test "the subscription page without a subscription offers one" do
      stnz_pricing
      sign_in
      get "/subscriptions"
      assert_response :success
      assert_select "a[href='/subscriptions/new']", "Buy a subscription"
    end

    test "the buy form, set up like Specialty Timbers" do
      stnz_pricing
      sign_in
      get "/subscriptions/new"
      assert_response :success
      assert_select "form.new_subscription[action='/subscriptions']"
      assert_select "input[type=radio][name='subscription[level]']", 3
      assert_includes css_select("h3").map { _1.text.strip }, "Farm Forestry Timbers Marketplace"
      assert_select "input[name='subscription[group_ids][]'][value='#{@fft.id}']"
      assert_select "input[name='products[#{@book.id}_amount]']"
      assert_select "#subscription_magazine_tier_new_zealand", 0
      assert_select "input[type=submit][value='Print and pay by direct credit']"
    end

    test "the buy form, set up like NZFFA" do
      nzffa_pricing
      sign_in
      get "/subscriptions/new"
      assert_response :success
      assert_includes css_select("h3").map { _1.text.strip }, "Select the Branches that you want to be a member of"
      assert_includes css_select("h3").map { _1.text.strip }, "Select the Special Interest Groups that you want to be a member of"
      assert_select "#main_group_selection select[name='subscription[main_group_id]']"
      assert_select "input[name='subscription[magazine_tier]']", 3
      assert_select "#subscription_receive_magazine"
      assert_select "#subscription_contribute"
    end

    test "a quote" do
      stnz_pricing
      sign_in
      post "/subscriptions/quote_new", params: { subscription: { level: "medium", group_ids: [@fft.id.to_s],
                                                                 begins_on: "2026-07-01", expires_on: "2026-12-31" },
                                                 products: { "#{@book.id}_amount" => "2" } }
      assert_response :success
      quote = response.parsed_body
      assert_equal ["1 July 2026", "31 December 2026"], quote.values_at("begins_on", "expires_on")
      assert_match(/\A\$\d+\.\d\d\z/, quote["price"])
      assert_match(/\A\$\d+\.\d\d\z/, quote["credit_card_fee"])
    end

    test "buying by card: a subscription and order with the surcharge, then payment" do
      stnz_pricing
      sign_in
      post "/subscriptions", params: { subscription: { level: "small", group_ids: [@fft.id.to_s],
                                                       begins_on: "2026-06-15", expires_on: "2026-12-31" },
                                       commit: "Pay by credit card" }
      sub = @ann.subscriptions.last
      order = sub.order
      assert_redirected_to "/orders/#{order.id}/make_payment"
      assert_equal ["small", [@fft.id]], [sub.level, sub.chosen_group_ids]
      assert_includes order.order_lines.map(&:kind), "surcharge"
      assert_equal order.order_lines.sum(&:amount), order.amount
      assert order.order_lines.find_by(key: "small").current_account_code
    end

    test "buying by direct credit goes to the printable form, with no surcharge" do
      stnz_pricing
      sign_in
      post "/subscriptions", params: { subscription: { level: "large" }, commit: "Print and pay by direct credit" }
      sub = @ann.subscriptions.last
      assert_redirected_to "/subscriptions/print?id=#{sub.id}"
      refute_includes sub.order.order_lines.map(&:kind), "surcharge"
      follow_redirect!
      assert_response :success
      # An invoice dated the day it was made (Dean, 26 December 2026).
      assert_select "h1", /\AInvoice\s/
      assert_match(/Date #{Date.current.strftime('%-d/%-m/%Y')}/, response.body)
      sub.order.update_columns(created_at: Time.zone.local(2026, 3, 4, 12))
      settings("membership.tax_number" => "12-345-678")
      get "/subscriptions/print", params: { id: sub.id }
      assert_select "h1", /\ATax Invoice\s/
      assert_match "Date 4/3/2026", response.body
      assert_match "Want to pay online?", response.body
      settings("membership.take_payments?" => "false")
      get "/subscriptions/print", params: { id: sub.id }
      assert_no_match "Want to pay online?", response.body
    end

    test "buying again reuses the abandoned subscription and its order" do
      stnz_pricing
      sign_in
      post "/subscriptions", params: { subscription: { level: "small" }, commit: "Print and pay by direct credit" }
      first = @ann.subscriptions.last
      post "/subscriptions", params: { subscription: { level: "large" }, commit: "Print and pay by direct credit" }
      assert_equal [first.id], @ann.subscriptions.reload.map(&:id)
      assert_equal "large", first.reload.level
      assert_equal 1, Order.where(subscription_id: first.id).count
    end

    test "a refused choice shows the form again" do
      stnz_pricing
      sign_in
      post "/subscriptions", params: { subscription: { level: "huge" }, commit: "Pay by credit card" }
      assert_response :success
      assert_select "#errorExplanation"
      assert_empty @ann.subscriptions
    end

    test "the subscription page for a paid subscription, renewing and adding features" do
      stnz_pricing
      paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 1, 5),
                        level: "small", groups: [@fft.id])
      sign_in
      get "/subscriptions"
      assert_select "a[href='/subscriptions/modify']", "Add features to your 2026 subscription"
      assert_select "a[href='/subscriptions/renew']", "Renew subscription for 2027"
      assert_select "a[href=?]", "/subscriptions/print?id=#{@ann.subscriptions.last.id}", "2026"
      get "/subscriptions/renew"
      assert_select "input#subscription_begins_on[value='2027-01-01']"
      assert_select "input#subscription_level_small[checked]"
      get "/subscriptions/modify"
      assert_select "form.edit_subscription input[name=_method][value=put]"
      post "/subscriptions/quote_upgrade", params: { subscription: { level: "large", group_ids: [@fft.id.to_s],
                                                                     begins_on: "2026-06-15", expires_on: "2026-12-31" } }
      assert_response :success
      assert response.parsed_body["credit"].start_with?("$")
    end

    test "upgrading: a new subscription replacing the running one once paid" do
      stnz_pricing
      current = paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 1, 5),
                                  level: "small")
      sign_in
      put "/subscriptions/upgrade", params: { subscription: { level: "large", begins_on: "2026-06-15", expires_on: "2026-12-31" },
                                              commit: "Print and pay by direct credit" }
      upgraded = @ann.subscriptions.last
      refute_equal current, upgraded
      assert_equal current.id, upgraded.order.old_subscription_id
      assert upgraded.order.order_lines.any? { _1.amount.negative? }, "a credit for the unused part"
      upgraded.order.update!(paid_on: TODAY, payment_method: "Cheque")
      assert current.reload.cancelled?
    end

    test "cancelling an unpaid subscription" do
      stnz_pricing
      sign_in
      post "/subscriptions", params: { subscription: { level: "small" }, commit: "Print and pay by direct credit" }
      post "/subscriptions/cancel"
      assert_redirected_to "/subscriptions"
      assert @ann.subscriptions.last.cancelled?
    end

    test "the printed invoice, set up like NZFFA" do
      nzffa_pricing
      settings("membership.postal_address" => "PO Box 10349\nWellington 6140", "membership.phone" => "+64 4 472 0432",
               "membership.tax_label" => "GST#", "membership.tax_number" => "13-843-503",
               "membership.bank_account" => "06 0501 0145507 00")
      @ann.update!(membership_id: 4321)
      { "Life member" => { note: "As you are a Life Member of NZFFA, your base subscription is paid by the association." },
        "Order number" => { detail_label: "Your order", print_detail: true }, "Private" => { detail_label: "Hidden" },
        "Ended" => { note: "Not any more" } }.each do |name, attributes|
        ReaderSpecialCase.create!(reader: @ann, special_case: SpecialCase.create!(name:, **attributes), detail: "PO-77 #{name}",
                                  ends_on: (Date.new(2025, 12, 31) if name == "Ended"))
      end
      paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 1, 5),
                        level: "0-10", main_group: @waikato.id, groups: [@fft.id],
                        magazine: Magazine::Choice.new(tier: "australia", copies: 1))
      sign_in
      get "/subscriptions/print"
      assert_response :success
      assert_select "h1", /Tax Invoice/
      assert_select "td.org-contact-details", /13-843-503/
      assert_select "b", /06 0501 0145507 00 .* 4321 Ann Smith/
      assert_select "p", /As you are a Life Member/
      assert_select "p", "Your order: PO-77 Order number"
      assert_no_match(/Hidden|PO-77 Private|Not any more/, response.body)
      assert_select "h3.gst-total", /\ATotal/, "overseas magazine: no GST"
      assert_select "#page", 0, "without the layout"
    end

    # Each site prints its own account from its settings; the number is
    # in no code or locale file. (A made-up number for Specialty Timbers.)
    test "the printed invoice's bank account is the site's own setting" do
      stnz_pricing
      paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 1, 5), level: "small")
      settings("membership.bank_account" => "12 3456 7890123 00")
      sign_in
      get "/subscriptions/print"
      assert_select "b", /Account No\. 12 3456 7890123 00 /
      assert_no_match(/0145507/, response.body)

      settings("membership.bank_account" => "")
      get "/subscriptions/print"
      assert_no_match(/Direct Crediting|Account No/, response.body, "no account set: no direct-credit line")
    end

    test "the printed renewal form signs the reader in from their emailed link" do
      stnz_pricing
      settings("membership.tax_number" => "12-345-678")
      paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 1, 5), level: "small")
      @ann.reset_perishable_token!
      get "/subscriptions/print_renewal", params: { reader_id: @ann.id, token: @ann.perishable_token }
      assert_response :success
      assert_select "h1", /Subscription Renewal\s+January 2027 - December 2027/
      assert_select "h3.gst-total", /GST Inclusive Total/

      settings("membership.tax_number" => "")
      get "/subscriptions/print_renewal", params: { reader_id: @ann.id, token: @ann.reload.perishable_token }
      assert_equal "Total", css_select("h3.gst-total").text.squish, "no tax number: no tax named"
    end

    test "the pages need a reader" do
      get "/subscriptions"
      assert_redirected_to "/account/login"
      get "/subscriptions/print_renewal", params: { reader_id: @ann.id, token: "wrong" }
      assert_redirected_to "/account/login"
    end
  end
end
