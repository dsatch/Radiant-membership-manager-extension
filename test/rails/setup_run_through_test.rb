require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/guide_answers"

module RadiantMembershipManager
  # The guided setup from an empty site to someone's first membership, for
  # two organisations like the ones this was first made for: one that
  # approves its members and charges nothing yet, and one with branches,
  # a magazine and payments on the website.
  class SetupRunThroughTest < ActionDispatch::IntegrationTest
    include AdminPages
    include GuideAnswers

    setup do
      ActionMailer::Base.deliveries.clear
      @providers = OnlinePayments.providers.dup
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: 100)
      Layout.create!(name: "Main", content: %(<html><body><r:content part="signals" /><r:content /></body></html>))
      admin_sign_in
    end
    teardown do
      OnlinePayments.providers.replace(@providers)
      Radiant::Config["reader.allow_registration?"] = "true"
    end

    def answer(question, to:, **params)
      put "#{GUIDE}/#{question}", params: { go: "next", **params }
      assert_redirected_to "#{GUIDE}/#{to}", -> { css_select("#guide_problems").text }
      follow_redirect!
      assert_response :ok
    end

    def rows(*all) = all.each_with_index.to_h { |row, i| [i.to_s, row] }
    def setting(key) = Radiant::Config["membership.#{key}"]
    def group(name) = RadiantReader::Group.find_by!(name:)

    # Goes ahead, then opens registration.
    def finish
      post "#{GUIDE}/create"
      assert_redirected_to "/admin/readers/setup", -> { css_select("#guide_problems").text }
      follow_redirect!
      assert_select "#setup_ready", 1, -> { css_select("#setup_missing").text }
      post "/admin/readers/setup/open"
      get "#{GUIDE}/check"
      assert_select "#guide_nothing"
      reset!
    end

    # Registers as a visitor would, with the link they're emailed.
    def register
      get "/account/register"
      assert_response :ok
      # The email box has a name of its own, as reader[email] catches spam.
      submit_form("form:has([name='reader[email]'])", { "reader[forename]" => "Ann", "reader[surname]" => "Smith", session[:email_field] => "ann@example.nz",
                                                                    "reader[password]" => "Rimu-2026", "reader[password_confirmation]" => "Rimu-2026" })
      assert_response :redirect, -> { css_select("form").text.squish }
      mail = ActionMailer::Base.deliveries.last
      assert_equal ["ann@example.nz"], mail.to
      get URI(Nokogiri::HTML(mail.body.decoded).at_css("a")["href"]).path
      follow_redirect! while response.redirect?
      @ann = RadiantReader::Reader.find_by!(email: "ann@example.nz")
      assert @ann.activated_at
      assert_equal %w[Newsletter Registered], @ann.groups.map(&:name).sort
    end

    test "one kind of membership, approved by the committee, with nothing to pay yet" do
      answer "organisation", to: "contact", name: "Example Timbers Incorporated", short_name: "ET"
      answer "contact", to: "charge", website: "https://timbers.example.org", contact_email: "office@timbers.example.org"
      answer "charge", to: "approval", charge: "free"
      answer "approval", to: "numbers", approval: "yes"
      answer "numbers", to: "address", numbers: "no"
      answer "address", to: "kinds", address: "magazine"
      answer "kinds", to: "levels", kinds: "one"
      answer "levels", to: "groups", rows: rows({ name: "Member" })
      answer "groups", to: "word-0", has_groups: "yes"
      answer "word-0", to: "names-0", word: "other", own: "Committees"
      answer "names-0", to: "cards-0", rows: rows({ name: "Main committee" })
      answer "cards-0", to: "about-0", rows: rows({ name: "Main committee", home: "make" })
      answer "about-0", to: "another-0", home_page: "private", friends: "no", officers: "yes", roles: %w[president secretary newsletter_editor]
      answer "another-0", to: "pages", another: "no"
      answer "pages", to: "newsletter", publish: "yes", members_home: "public"
      answer "newsletter", to: "emails", has_newsletter: "yes", newsletter_name: "Newsletter"
      answer "emails", to: "layout"
      answer "layout", to: "check", layout: "Main"
      finish

      register
      post "/membership/join", params: { reader: { phone: "03 555 1234" }, membership_application: { reason: "I grow trees", agreed_to_rules: "1" } }
      application = MembershipApplication.sole
      assert_equal ["office@timbers.example.org"], ActionMailer::Base.deliveries.last.to
      reset!
      admin_sign_in
      post "/admin/readers/applications/#{application.id}/approve", params: { amount: "0.00" }
      assert_equal %w[Members Newsletter], @ann.reload.groups.map(&:name).sort
      assert_equal "Your ET membership application is approved", ActionMailer::Base.deliveries.last.subject
    end

    test "levels, branches, a magazine, donations and paying on the website" do
      OnlinePayments.register(:windcave, name: "Windcave") { :gateway }
      answer "organisation", to: "contact", name: "Example Forestry Association", short_name: "EFA"
      answer "contact", to: "charge", website: "https://forestry.example.org", contact_email: "office@forestry.example.org", postal_address: "PO Box 1\nTown"
      answer "charge", to: "approval", charge: "website"
      answer "approval", to: "numbers", approval: "no"
      answer "numbers", to: "address", numbers: "no"
      answer "address", to: "kinds", address: "magazine"
      answer "kinds", to: "levels", kinds: "several"
      answer "levels", to: "extra", rows: rows({ name: "Under 10 hectares", price: "50" }, { name: "10 to 40 hectares", price: "70" }, { name: "Over 40 hectares", price: "110" })
      answer "extra", to: "groups", extra: "yes", extra_name: "Admin levy", extra_price: "34"
      answer "groups", to: "word-0", has_groups: "yes"
      answer "word-0", to: "names-0", word: "Branches"
      answer "names-0", to: "cards-0", rows: rows({ name: "North" }, { name: "Central" }, { name: "South" })
      answer "cards-0", to: "about-0", rows: rows({ name: "North", home: "make", levy: "15" }, { name: "Central", home: "make", levy: "0" }, { name: "South", home: "make", levy: "7.50" })
      answer "about-0", to: "another-0", main: "yes", home_page: "public", friends: "yes", officers: "yes", roles: %w[secretary president treasurer]
      answer "another-0", to: "word-1", another: "yes"
      answer "word-1", to: "names-1", word: "Interest groups"
      answer "names-1", to: "cards-1", rows: rows({ name: "Cypress" }, { name: "Natives" })
      answer "cards-1", to: "about-1", rows: rows({ name: "Cypress", home: "none", levy: "20" }, { name: "Natives", home: "none", levy: "0" })
      answer "about-1", to: "another-1", friends: "no", officers: "no"
      answer "another-1", to: "pages", another: "no"
      answer "pages", to: "newsletter", publish: "yes", members_home: "public"
      answer "newsletter", to: "emails", has_newsletter: "yes", newsletter_name: "Newsletter"
      answer "emails", to: "magazine"
      answer "magazine", to: "tiers", has_magazine: "yes", magazine_name: "The Grower", magazine_pricing: "tier", magazine_alone: "yes"
      answer "tiers", to: "paying", tiers: rows({ name: "New Zealand", price: "50" }, { name: "Australia", price: "75" }, { name: "Rest of world", price: "90" })
      answer "paying", to: "tax", pay_by: "both", bank_account: "00-0000-0000000-00", payment_provider: "windcave", surcharge_percent: "2"
      answer "tax", to: "donations", taxed: "yes", tax_name: "GST", tax_number: "00-000-000", currency: "NZD"
      answer "donations", to: "layout", has_donations: "yes", fund_name: "Research Fund", signatory: "The Treasurer"
      answer "layout", to: "check", layout: "Main"
      finish

      register
      get "/membership/join"
      assert_response :ok
      post "/membership/join", params: { reader: { post_line1: "1 Tree Road", post_city: "Town", postcode: "0110" } }
      assert_redirected_to "/subscriptions/new"
      follow_redirect!
      assert_response :ok
      level = LevelRecord.find_by!(name: "10 to 40 hectares").key
      tier = MagazineTierRecord.find_by!(name: "New Zealand").key
      post "/subscriptions", params: { subscription: { level:, main_group_id: group("North").id, group_ids: ["", group("Cypress").id], receive_magazine: "1", magazine_tier: tier,
                                                       magazine_copies: "1", contribute: "1", contribution_amount: "25", contribution_is_donation: "1" }, commit: "Print and pay by direct credit" }
      assert_response :redirect
      order = @ann.reload.subscriptions.sole.order
      assert_includes order.order_lines.map { _1.amount.to_f }, 25.0, "the donation"
      full = Pricing.new.calculator.quote(term: Term.year(2027), level:, main_group: group("North").id, groups: [group("Cypress").id], magazine: Magazine::Choice.new(tier:, copies: 1))
      assert_equal 70 + 34 + 15 + 20 + 50, full.total.to_i
      assert_equal %w[Newsletter Registered], @ann.groups.reload.map(&:name).sort, "until they've paid"
      reset!
      admin_sign_in
      put "/admin/orders/#{order.id}", params: { order: { payment_method: "Direct Credit", paid_on: Date.current.iso8601 } }
      assert_equal %w[Cypress Members Newsletter North], @ann.reload.groups.map(&:name).sort
    end
  end
end
