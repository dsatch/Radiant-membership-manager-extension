require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # Somebody else paying for a member (Paying): choosing them, whose the
  # invoice, emails and receipt are, what each can see and do, and renewing.
  class PayingTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages
    include ActionMailer::TestHelper

    PATH = "/admin/readers/special_cases"

    setup do
      travel_to Date.new(2026, 8, 15)
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      nzffa_pricing
      settings("membership.name" => "Example Growers", "membership.short_name" => "Growers", "membership.website" => "https://growers.example.nz",
               "membership.sender_email" => "office@growers.example.nz", "membership.bank_account" => "00-0000-0000000-00",
               "membership.features.subscriptions_open?" => "true", "membership.take_payments?" => "true")
      @acme = reader("Pat", "Accounts", organisation: "Acme Ltd", post_line1: "9 Mill Lane", post_city: "Rotorua", postcode: "3010", phone: "07 111")
      @bo = reader("Bo", "Grower")
      @case = SpecialCase.create!(name: "Employer pays", paid_by_another: true)
      ActionMailer::Base.deliveries.clear
    end

    def reader(forename, surname, **rest)
      RadiantReader::Reader.create!(forename:, surname:, email: "#{forename.downcase}@example.nz", password: "Pinewood7", password_confirmation: "Pinewood7",
                                    activated_at: Time.current, post_line1: "1 Road", post_city: "Town", postcode: "1000", **rest)
    end
    def pays(member = @ann, payer = @acme, **rest) = ReaderSpecialCase.create!(reader: member, special_case: @case, payer:, **rest)
    def subscribe(member = @ann, year: 2026, paid_on: nil)
      sub = Subscription.new(reader: member, begins_on: Date.new(year, 1, 1), expires_on: Date.new(year, 12, 31))
      sub.choices = { level: "0-10", main_group: @waikato.id, groups: [] }
      sub.save!
      order = Order.new(subscription: sub)
      order.lines_from(Pricing.new.quote(member, MemberSubscriptions::Form.new(begins_on: sub.begins_on, expires_on: sub.expires_on, choices: sub.choices)).lines)
      order.update!(paid_on:, payment_method: paid_on && "Cheque")
      sub.reload
    end
    # Opens a page as someone, by the link an email would have.
    def open_as(who, path) = (reset!; get path, params: { reader_id: who.id, token: MemberLinks.token(who.reload) })
    def mails = ActionMailer::Base.deliveries
    def body(mail) = Nokogiri::HTML(mail.body.to_s).text.squish

    test "the wizard: chosen for each, or the same for everyone" do
      admin_sign_in
      SpecialCase.delete_all
      get "#{PATH}/wizard"
      submit_form "#guide_form", "choose[]" => "paid_by_another", "go" => "next"
      assert_select "table.answers td", "Somebody else, chosen for each reader"
      submit_form "#guide_form", "go" => "change-0-payer"
      submit_form "#guide_form", "answers[paid_by]" => "same", "go" => "next"
      assert_select "#guide_problems", "Choose who pays"
      submit_form "#guide_form", "answers[payer]" => "Nobody", "go" => "next"
      assert_select "#guide_problems", /There isn't one reader called Nobody/
      submit_form "#guide_form", "answers[payer]" => "pat@example.nz", "go" => "check"
      submit_form "#guide_form", "go" => "save"
      made = SpecialCase.sole
      assert_equal [true, @acme], [made.paid_by_another, made.payer]
      get "#{PATH}/wizard?id=#{made.id}"
      submit_form "#guide_form", "go" => "next"
      submit_form "#guide_form", "go" => "next"
      assert_select "#case_payer[value=?]", "Pat Accounts (reader #{@acme.id})"
      submit_form "#guide_form", "answers[paid_by]" => "self", "go" => "next"
      2.times { submit_form "#guide_form", "go" => "next" }
      submit_form "#guide_form", "go" => "save"
      assert_equal [false, nil], [made.reload.paid_by_another, made.payer]
    end

    test "looking a payer up, by name, email or organisation" do
      get "#{PATH}/payers", params: { q: "acme" }
      assert_response :redirect, "administrators only"
      admin_sign_in
      { "acme" => 1, "pat@" => 1, "a" => 0, "%%" => 0, "zz" => 0 }.each do |q, count|
        get "#{PATH}/payers", params: { q: }
        assert_equal count, response.parsed_body.size, q
      end
      other = reader("Lee", "Club (#{@acme.id})")
      assert_equal other, Paying.find(other.name), "a name ending in a number"
      assert_equal @acme, Paying.find(Paying.label(@acme))
      other.update_columns(name: @acme.name)
      assert_nil Paying.find("Pat Accounts"), "two have the name"
    end

    test "choosing them on the reader's page" do
      admin_sign_in
      url = "/admin/readers/#{@ann.id}"
      tick = ->(payer) { put url, params: { reader: { notes: "x" }, special_cases: { @case.id.to_s => { held: "1", payer: } } } }
      { "" => /choose who pays/, "Zed" => /isn't one reader/, "ann@example.nz" => /own payer/ }.each do |given, message|
        given = @ann.email if given.start_with?("ann")
        tick.(given)
        assert_response :unprocessable_entity
        assert_select "#reader_special_cases .error", message
        assert_empty ReaderSpecialCase.all
      end
      tick.(Paying.label(@acme))
      assert_equal @acme, @ann.payer_on
      get "#{url}/edit"
      assert_select "#reader_special_cases input[value=?]", Paying.label(@acme)
      get "/admin/readers/#{@acme.id}/edit"
      assert_select "#pays_for", /Ann Smith/
      get PATH
      assert_select "#special_case_#{@case.id}", /Paid by Pat Accounts/
      # One given for an old code, with nobody chosen, doesn't stop the page being saved.
      ReaderSpecialCase.update_all(payer_id: nil)
      tick.("")
      assert_response :redirect
      assert_nil @ann.payer_on
      get "#{url}/edit"
      assert_select "#reader_special_cases .note", /charged themselves/
    end

    test "the invoice is the payer's from when it's made, until the last day" do
      pays(ends_on: Date.new(2026, 12, 31))
      order = subscribe.order
      assert_equal [@acme, @acme], [order.payer, order.bill_to]
      assert_nil subscribe(year: 2027).order.payer, "it has ended by then"
      ReaderSpecialCase.update_all(payer_id: @bo.id)
      order.reload.update!(details: "changed")
      assert_equal @acme, order.reload.payer
      assert_equal @bo, subscribe.order.payer
      free = SpecialCase.create!(name: "A free one", paid_by_another: true, payer: @acme)
      ReaderSpecialCase.create!(reader: @ann, special_case: free)
      assert_equal @acme, @ann.payer_on, "the first by name"
      assert_equal({ @ann.id => @acme }, Paying.payers)
      assert_nil Paying.payer_of(@acme.tap { ReaderSpecialCase.create!(reader: _1, special_case: free) }), "not their own"
    end

    test "the member's own pages say who pays, without their address, and don't ask for money" do
      pays
      sub = subscribe
      open_as @ann, "/subscriptions/print"
      get "/subscriptions"
      assert_select "p", /Pat Accounts pays your subscription/
      assert_select "a[href*=make_payment]", 0
      get "/account"
      assert_select "a[href*=make_payment]", 0
      get "/subscriptions/print?id=#{sub.id}"
      assert_select ".recipient h2", /Acme Ltd/
      refute_match(/Mill Lane|07 111|pat@example/, response.body)
      get "/orders/#{sub.order.id}/show_payment_info"
      assert_response :redirect
      get "/membership/paying/invoices/#{sub.order.id}"
      assert_response :not_found
    end

    test "choosing a subscription sends the payer the invoice, with no card surcharge" do
      pays
      open_as @ann, "/subscriptions/print"
      get "/subscriptions/new"
      assert_select "button[name=commit]", "Save my choices"
      assert_select "input[type=submit][value*=credit]", 0
      choices = { level: "0-10", main_group_id: @waikato.id, group_ids: [@waikato.id], begins_on: "2026-08-15", expires_on: "2026-12-31" }
      post "/subscriptions", params: { subscription: choices, commit: "Pay by credit card" }
      assert_redirected_to "/subscriptions"
      order = @ann.subscriptions.sole.order
      assert_equal @acme, order.payer
      refute_includes order.order_lines.map(&:kind), "surcharge"
      assert_equal [["pat@example.nz"]], mails.map(&:to)
      assert_match(/membership invoice for Ann Smith/, body(mails.sole))
      assert_match(/emailed the invoice to Pat Accounts/, flash[:notice])
      # Changed before it's paid, once nobody else pays: it's the member's.
      ReaderSpecialCase.delete_all
      post "/subscriptions", params: { subscription: choices, commit: MemberSubscriptions::BY_DIRECT_CREDIT }
      assert_equal [order.id, nil], [@ann.subscriptions.sole.order.id, order.reload.payer]
    end

    test "the payer sees the invoices and pays them, and the receipt is theirs" do
      pays
      sub = subscribe
      other = subscribe(@bo)
      open_as @acme, "/membership/paying"
      assert_select "#paying_invoices tr", 2
      assert_select "#paying_order_#{sub.order.id}", /Ann Smith.*2026/m
      get "/membership/paying/invoices/#{sub.order.id}"
      assert_select ".recipient h2", /Acme Ltd.*Pat Accounts.*9 Mill Lane/m
      assert_select ".paid_for", "For: Ann Smith"
      assert_select ".gst-total", /\$126\.00/
      assert_select ".member-details", /#{@ann.member_number}/
      get "/orders/#{sub.order.id}/show_payment_info"
      assert_response :success
      assert_select "p", /Ann Smith/
      get "/orders/#{other.order.id}/show_payment_info"
      assert_response :redirect, "not theirs"
      get "/account"
      assert_select ".paying", /You have one invoice to pay/
      sub.order.paid!("Cheque")
      assert_equal [["pat@example.nz"]], mails.map(&:to)
      assert_match(/for Ann Smith's membership/, body(mails.sole))
      assert_includes @ann.reload.group_ids, @members.id
      refute_includes @acme.reload.group_ids, @members.id
    end

    test "signing out, or somebody else, can't see a payer's invoice" do
      pays
      order = subscribe.order
      get "/membership/paying/invoices/#{order.id}"
      assert_response :redirect
      open_as @bo, "/membership/paying"
      assert_select "#paying_invoices", 0
      post "/membership/paying/renew", params: { member_id: @ann.id, year: 2027 }
      assert_response :not_found
      assert_equal 1, Subscription.count
    end

    test "renewing for a member, once" do
      pays
      pays(@bo, @acme, ends_on: Date.new(2026, 12, 31))
      [@ann, @bo].each { subscribe(_1, paid_on: Date.new(2026, 1, 5)) }
      open_as @acme, "/membership/paying"
      assert_select "#paying_renewals tr", 2, "not Bo, whom they've stopped paying for by then"
      assert_select "#paying_renewals td", "$126.00"
      2.times { post "/membership/paying/renew", params: { member_id: @ann.id, year: 2027 } }
      assert_redirected_to "/membership/paying"
      made = @ann.subscriptions.where(begins_on: Date.new(2027, 1, 1)).sole
      assert_equal [@acme, false, 126], [made.order.payer, made.paid?, made.order.amount.to_i]
      get "/membership/paying"
      assert_select "#paying_renewals", 0
    end

    test "renewal emails go to the payer, once for everyone they pay for" do
      [@ann, @bo].each { |member| pays(member); subscribe(member, paid_on: Date.new(2026, 1, 5)) }
      lee = reader("Lee", "Own")
      subscribe(lee, paid_on: Date.new(2026, 1, 5))
      mails.clear
      result = RenewalReminderRun.new(on: Date.new(2026, 12, 1)).deliver
      assert_equal [[], 3], [result.failed, result.sent.size]
      assert_equal %w[lee@example.nz pat@example.nz], mails.flat_map(&:to).sort
      assert_match(/Ann Smith and Bo Grower/, body(mails.find { _1.to == ["pat@example.nz"] }))

      mails.clear
      renewals = Renewals.new(2027)
      assert_equal 3, renewals.email.done.size
      assert_equal %w[lee@example.nz pat@example.nz], mails.flat_map(&:to).sort
      # A payer without an email address is posted their forms.
      @acme.update_columns(email: "")
      assert_equal [@ann, @bo], Renewals.new(2027).by_post.map(&:reader)
      mails.clear
      Renewals.new(2027).renew
      assert_equal [["lee@example.nz"]], mails.map(&:to)
      assert_equal [@ann, @bo], Renewals.new(2027).invoices_to_print.map(&:reader)
    end

    test "a donation's receipt is for whoever paid" do
      pays
      sub = subscribe
      sub.update!(contribution_amount: 50, contribution_is_donation: true)
      receipt = sub.order.reload.donation_receipt(Pricing.new, Date.current)
      assert_equal "pat@example.nz", Array(receipt.to).first
      assert_match(/Pat Accounts/, receipt.inspect)
    end

    test "someone approved whose payer gets the invoice" do
      pays
      sub = subscribe
      application = MembershipApplication.new(reader: @ann)
      mail = MembershipMailer.application_approved(application, sub)
      assert_match(/Pat Accounts is paying your subscription/, body(mail))
    end

    test "a payer who's needed isn't deleted" do
      admin_sign_in
      tick = pays
      delete "/admin/readers/#{@acme.id}"
      assert_redirected_to "/admin/readers/#{@acme.id}/edit"
      assert_match(/can't be deleted yet/, flash[:error])
      refute @acme.reload.destroy
      order = subscribe.order
      tick.destroy!
      refute @acme.destroy, "an invoice to pay"
      order.update!(paid_on: Date.current, payment_method: "Cheque")
      assert @acme.reload.destroy
      assert_equal @ann, order.reload.bill_to
    end

    test "the admin's order pages say who pays" do
      pays
      order = subscribe.order
      admin_sign_in
      get "/admin/orders"
      assert_select "td", /Ann Smith \(paid by Pat Accounts\)/
      get "/admin/orders/#{order.id}"
      assert_select "#order_payer", /Pat Accounts/
      get "/admin/subscriptions/#{order.subscription_id}/print"
      assert_select ".recipient h2", /9 Mill Lane/
    end
  end
end
