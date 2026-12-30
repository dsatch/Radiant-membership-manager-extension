require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/guide_answers"
require_relative "../support/ledger"

module RadiantMembershipManager
  # The guided setup's third part: newsletters, the magazine, being paid,
  # tax, the accounts, donations, the layout and the emails.
  class AdminSetupGuideDetailsTest < ActionDispatch::IntegrationTest
    include AdminPages
    include GuideAnswers

    PATH = GUIDE

    setup do
      admin_sign_in
      @providers = OnlinePayments.providers.dup
      Layout.create!(name: "Plain", content: "<html><r:title /></html>")
      Layout.create!(name: "Main", content: %(<r:content /><r:content part="signals" />))
    end
    teardown do
      OnlinePayments.providers.replace(@providers)
      Accounting.reset!
      Radiant::Config["reader.allow_registration?"] = "true"
    end

    def answer(question, go: "next", **params) = put("#{PATH}/#{question}", params: { go:, **params })
    def setting(key) = Radiant::Config["membership.#{key}"]
    def rows(*all) = all.each_with_index.to_h { |row, i| [i.to_s, row] }
    def lines(question) = css_select("#guide_check_#{question} li").map { _1.text.squish }

    # Answers up to the third part, without groups.
    def begin_with(charge: "website")
      answer "organisation", name: "Smith & Sons Club"
      answer "contact", website: "https://club.example.org", contact_email: "office@club.example.org"
      answer "charge", charge: charge
      answer "approval", approval: "no"
      answer "numbers", numbers: "no"
      answer "address", address: "magazine"
      answer "kinds", kinds: "one"
      answer "levels", rows: { "0" => { name: "Member", price: "20", code: "200" } }
      answer "extra", extra: "no" unless charge == "free"
      answer "groups", has_groups: "no"
    end

    def create!
      post "#{PATH}/create"
      assert_redirected_to "/admin/readers/setup"
    end

    test "newsletters, a magazine, payments, tax, donations, the layout and emails are all set up" do
      OnlinePayments.register(:windcave, name: "Windcave") { :gateway }
      begin_with
      assert_redirected_to "#{PATH}/newsletter"
      follow_redirect!
      assert_match(/\ARecommended\..*unsubscribe/, css_select("#guide_has_newsletter_yes + span small").text)
      answer "newsletter", has_newsletter: "yes", newsletter_name: "Club News"
      assert_redirected_to "#{PATH}/emails"
      follow_redirect!
      assert_select "#guide_email_welcome_subject[value='Welcome to Smith & Sons Club']"
      assert_match "Smith &amp; Sons Club", css_select("#guide_email_activation_body").text
      bodies = %w[activation password_reset welcome].to_h { |f| [f, { subject: css_select("#guide_email_#{f}_subject").first["value"], body: css_select("#guide_email_#{f}_body").text }] }
      answer "emails", emails: bodies.merge("welcome" => bodies["welcome"].merge(subject: "Kia ora"))
      assert_redirected_to "#{PATH}/magazine"
      answer "magazine", has_magazine: "yes", magazine_name: "The Whistle", magazine_pricing: "flat", magazine_price: "$30", magazine_alone: "yes"
      assert_redirected_to "#{PATH}/tiers"
      follow_redirect!
      assert_select "h1", "Where do you post The Whistle?"
      assert_select "#guide_example tr", /The Whistle/
      assert_select "[data-setup-guide-target=rows] .row", 3
      answer "tiers", tiers: rows({ name: "New Zealand", price: "35" }, { name: "Overseas", price: "49.50" })
      assert_redirected_to "#{PATH}/paying"
      follow_redirect!
      assert_select "input[name=pay_by]", 4
      answer "paying", pay_by: "both", bank_account: "12-3456-0000001-00", payment_provider: "windcave", surcharge_percent: "1.5"
      assert_redirected_to "#{PATH}/tax"
      answer "tax", taxed: "yes", tax_name: "GST", tax_number: "11-222-333", currency: "nzd"
      assert_redirected_to "#{PATH}/donations", "no accounting system"
      answer "donations", has_donations: "yes", fund_name: "Junior Fund", signatory: "Ann\r\nTreasurer", charity_statement: ""
      assert_redirected_to "#{PATH}/layout"
      follow_redirect!
      assert_select "label", /Plain.*doesn't seem to include <r:content \/>/m
      answer "layout", layout: "Main"
      assert_redirected_to "#{PATH}/check"
      assert_equal({ "welcome" => { "subject" => "Kia ora" } }, SetupAnswers.current.answers["emails"], "only what's changed is kept")

      follow_redirect!
      assert_equal ["Email newsletters: a new group called Club News", "Registered but not joined: a new group called Registered"], lines("newsletter")
      assert_includes lines("magazine"), "Members' magazine price: 30"
      assert_equal ["New Zealand, NZD 35.00", "Overseas, NZD 49.50"], lines("tiers").map { _1.delete_prefix("New: ") }
      assert_includes lines("paying"), "Bank account: 12-3456-0000001-00"
      assert_equal ["Fund name: Junior Fund", "Receipt signatory: Ann, Treasurer"], lines("donations").last(2)
      assert_equal 3, lines("emails").size
      assert_no_match(/: -(\s|<)/, response.body, "no made-up account codes")
      assert_select "#guide_example tfoot td", "NZD 50.00"
      assert_equal [0, 0, 0], [RadiantReader::Group, MagazineTierRecord, RadiantReader::Message].map(&:count), "nothing's made yet"

      create!
      assert_match(/2 delivery areas, 3 emails/, flash[:notice].sub(" and", ""))
      assert_equal ["Club News", "Registered"], %w[newsletter non_members].map { RadiantReader::Group.find(setting("#{_1}_group_id")).name }
      assert_equal [nil, nil], %w[newsletter non_members].map { RadiantReader::Group.find(setting("#{_1}_group_id")).parent }
      assert_equal ["The Whistle", "flat", "30", "-", true], %w[magazine.name magazine.member_pricing magazine.member_price magazine.member_account_code magazine.without_membership?].map { setting(_1) }
      assert_equal [["new-zealand", 35], ["overseas", 49.5]], MagazineTierRecord.ordered.map { [_1.key, _1.price_per_copy.to_f] }
      assert_equal ["12-3456-0000001-00", "windcave", "1.5", "-"], %w[bank_account payment_provider surcharge_percent surcharge_account_code].map { setting(_1) }
      assert_equal %w[GST GST# 11-222-333 NZD], %w[tax_name tax_label tax_number currency].map { setting(_1) }
      assert_equal "Main", Radiant::Config["reader.layout"]
      assert_equal "Kia ora", RadiantReader::Message.functional("welcome").subject
      assert_match "<r:recipient:activation_url />", RadiantReader::Message.functional("activation").body
      assert_empty SetupChecks.new.problems, "ready to open"
      assert_equal 50, Pricing.new.calculator.quote(term: Term.year(2027), level: LevelRecord.first.key).total.to_i

      get "#{PATH}/check"
      assert_select "#guide_nothing"
    end

    test "people who've only registered always have a group, whatever its name has to be" do
      begin_with charge: "free"
      answer "newsletter", has_newsletter: "yes", newsletter_name: "Registered"
      answer "layout", layout: "Main"
      answer "emails"
      get "#{PATH}/check"
      assert_equal ["Email newsletters: a new group called Registered", "Registered but not joined: a new group called Registered but not joined"], lines("newsletter")
      create!
      assert_equal "Registered but not joined", RadiantReader::Group.find(setting("non_members_group_id")).name
    end

    test "how to set up cards and accounts is explained where people pay" do
      begin_with charge: "invoice"
      answer "newsletter", has_newsletter: "no"
      get "#{PATH}/paying"
      assert_select "#guide_connect_card li", 5
      assert_select "#guide_connect_card li", /choose for people to pay on the website/
      assert_select "#guide_connect_accounts li", 2
      assert_select "#guide_connect_accounts li", /install the extension for your accounting system/
      Accounting.use(Ledger.new(ready: false))
      get "#{PATH}/paying"
      assert_select "#guide_connect_accounts summary", /your accounts in Ledger.*not set up/m
      assert_select "#guide_connect_accounts li", 1
      answer "charge", charge: "website"
      OnlinePayments.register(:windcave, name: "Windcave") { :gateway }
      answer "extra", extra: "no"
      answer "magazine", has_magazine: "no"
      get "#{PATH}/paying"
      assert_select "#guide_connect_card li", 4
      assert_select "#guide_connect_card summary", /installed: Windcave/
    end

    test "the Setup page has a shortcut to each part that's been reached" do
      get "/admin/readers/setup"
      assert_select "#guide_parts", 0
      begin_with charge: "invoice"
      get "/admin/readers/setup"
      assert_equal ["✓ About you", "✓ How people join", "✓ Membership levels", "✓ Groups", "Keeping in touch"], css_select("#guide_parts button").map(&:text)
      assert_select "#guide_parts form[action='#{PATH}/groups']", 1
      the_rest
      create!
      get "/admin/readers/setup"
      assert_equal ["✓ About you", "✓ How people join", "✓ Membership levels", "✓ Groups", "✓ Keeping in touch", "✓ Getting paid", "✓ How it looks"], css_select("#guide_parts button").map(&:text)
      get "#{PATH}/paying"
      assert_response :ok
    end

    test "coming back to change something, whatever answers are waiting" do
      begin_with charge: "invoice"
      the_rest
      create!
      get "/admin/readers/setup"
      assert_select "#guide_go button", 1

      # Answers that change nothing aren't changes waiting to be made.
      answer "charge", charge: "invoice"
      get "/admin/readers/setup"
      assert_select "#guide_parts button", 7
      assert_select "#guide_waiting", 0
      assert_equal ["Start the guided setup"], css_select("#guide_go button").map(&:text)
      get "#{PATH}/check"
      assert_select "#guide_create button.next", "Finish"
      post "#{PATH}/create"
      assert_redirected_to "/admin/readers/setup"
      assert_equal 0, SetupAnswers.count

      # One that does is said to be waiting, and the parts stay.
      answer "contact", website: "https://new.example.org", contact_email: "office@example.org"
      get "/admin/readers/setup"
      assert_select "#guide_parts button", 7
      assert_select "#guide_waiting"
      assert_equal ["Check my changes and finish", "Forget my answers and start again"], css_select("#guide_go button").map(&:text)

      # An email already written has a link to where it's changed.
      get "#{PATH}/emails"
      assert_select "#guide_email_activation a[href*='/messages/']", "Change this email"
    end

    test "a free organisation is asked nothing about money" do
      begin_with charge: "free"
      answer "newsletter", has_newsletter: "no"
      assert_redirected_to "#{PATH}/emails"
      answer "emails"
      assert_redirected_to "#{PATH}/layout"
      follow_redirect!
      assert_select "nav button", text: /Getting paid/, count: 0
      answer "layout", layout: "Main"
      create!
      assert_equal ["", false, ""], [setting("newsletter_group_id").to_s, setting("features.magazine?"), setting("bank_account").to_s]
      assert_equal %w[activation password_reset welcome], RadiantReader::Message.pluck(:function_id).sort
    end

    test "an electronic magazine: one price, no delivery areas, and a group for whoever gets it" do
      begin_with
      answer "newsletter", has_newsletter: "no"
      answer "emails"
      yes = { has_magazine: "yes", magazine_name: "The Whistle", magazine_format: "electronic", magazine_alone: "no" }
      answer "magazine", **yes, magazine_pricing: "optional"
      assert_response :unprocessable_entity
      assert_match "Type the magazine's price", CGI.unescapeHTML(css_select("#guide_problems").text)
      answer "magazine", **yes, magazine_pricing: "optional", magazine_price: "12"
      assert_redirected_to "#{PATH}/paying"
      answer "paying", pay_by: "later"
      answer "tax", taxed: "no", currency: "NZD"
      answer "donations", has_donations: "no"
      answer "layout", layout: "Main"
      follow_redirect!
      assert_includes lines("magazine"), "Posted or electronic: Electronic"
      assert_includes lines("magazine"), "People who get the magazine: a new group called The Whistle"
      assert_empty lines("tiers")
      create!
      assert_equal %w[electronic optional 12], %w[format member_pricing member_price].map { setting("magazine.#{_1}") }
      assert_equal "The Whistle", RadiantReader::Group.find(setting("magazine_group_id")).name
      assert_equal 0, MagazineTierRecord.count
      assert_empty SetupChecks.new.problems
      assert SetupGuide.new.nothing_to_do?
      # Posted from now on: the areas are asked for, and it says about addresses.
      answer "address", address: "never"
      get "#{PATH}/magazine"
      assert_select "#guide_no_addresses", /have to give a postal address/
      answer "magazine", **yes, magazine_format: "posted", magazine_pricing: "tier"
      assert_redirected_to "#{PATH}/tiers"
      # Priced by where it goes means nothing for one that's electronic.
      answer "magazine", **yes, magazine_pricing: "tier", magazine_price: "12"
      assert_equal "flat", SetupGuide.new["magazine_pricing"]
      assert_empty SetupGuide.new.details.jobs.select { _1.kind == "magazine" }
    end

    test "people who pay by invoice aren't offered cards, a magazine or donations" do
      OnlinePayments.register(:windcave, name: "Windcave") { :gateway }
      begin_with charge: "invoice"
      answer "newsletter", has_newsletter: "no"
      answer "emails"
      assert_redirected_to "#{PATH}/paying"
      follow_redirect!
      assert_equal %w[bank later], css_select("input[name=pay_by]").map { _1["value"] }
      answer "paying", pay_by: "card", payment_provider: "windcave"
      assert_select "#guide_paying_none", 0
      get "#{PATH}/donations"
      assert_redirected_to "#{PATH}/tax"
    end

    test "answers that won't do say why" do
      OnlinePayments.register(:windcave, name: "Windcave") { :gateway }
      begin_with
      members = RadiantReader::Group.create!(name: "Old members")
      Radiant::Config["membership.past_members_group_id"] = members.id.to_s
      wrong = lambda do |question, messages|
        messages.each do |params, message|
          answer question, **params
          assert_response :unprocessable_entity, params.inspect
          assert_select "#guide_problems p", message
        end
      end
      wrong["newsletter", { {} => /Choose one/, { has_newsletter: "yes", newsletter_name: " " } => /what the newsletter group/,
                            { has_newsletter: "yes", newsletter_name: "old members" } => /is for something else/,
                            { has_newsletter: "yes", newsletter_name: "members" } => /More than one group/ }]
      answer "newsletter", has_newsletter: "no"
      wrong["emails", { { emails: { activation: { subject: "Hi", body: "No link" } } } => /must include its link/, { emails: { password_reset: { subject: "", body: "" } } } => /needs both/, { emails: { welcome: { subject: "Hi", body: "" } } } => /needs both/ }]
      answer "emails", emails: { welcome: { subject: "", body: "" } }
      yes = { has_magazine: "yes", magazine_name: "Mag", magazine_pricing: "tier", magazine_alone: "no" }
      wrong["magazine", { {} => /Choose one/, yes.merge(magazine_name: "") => /magazine's name/, yes.merge(magazine_pricing: "x") => /how members get/, yes.merge(magazine_pricing: "flat", magazine_price: "lots") => /magazine's price/ }]
      answer "magazine", **yes
      wrong["tiers", { { tiers: rows({ name: "", price: "1" }) } => /every delivery area a name/, { tiers: rows({ name: "NZ", price: "" }) } => /every delivery area a price/, { tiers: rows({ name: "NZ", price: "1" }, { name: "nz", price: "1" }) } => /More than one is called NZ/ }]
      answer "tiers", tiers: rows({ name: "NZ", price: "1" })
      wrong["paying", { {} => /Choose one/, { pay_by: "bank" } => /bank account number/, { pay_by: "card", payment_provider: "nobody" } => /who takes your card/, { pay_by: "card", payment_provider: "windcave", surcharge_percent: "lots" } => /percentage from 0 to 100/ }]
      answer "paying", pay_by: "later"
      wrong["tax", { {} => /Answer every/, { taxed: "yes", currency: "NZD", tax_name: "GST" } => /tax number/, { taxed: "no", currency: "dollars" } => /three-letter code/, { taxed: "no" } => /three letters/ }]
      answer "tax", taxed: "no", currency: "NZD"
      wrong["donations", { {} => /Choose one/, { has_donations: "yes" } => /fund is called/ }]
      answer "donations", has_donations: "no"
      wrong["layout", { {} => /Choose a layout/, { layout: "Nope" } => /Choose a layout/ }]
      answer "layout", layout: "Main"
      assert_redirected_to "#{PATH}/check"
      create!
      assert_equal 2, RadiantReader::Message.count, "no welcome email"
      get "#{PATH}/check"
      assert_select "#guide_nothing", 1, "and it isn't asked for again"
    end

    test "with an accounting system, each thing people pay for has its account" do
      Accounting.use(Ledger.new)
      OnlinePayments.register(:windcave, name: "Windcave") { :gateway }
      begin_with
      answer "newsletter", has_newsletter: "no"
      yes = { has_magazine: "yes", magazine_name: "Mag", magazine_pricing: "flat", magazine_price: "5", magazine_alone: "yes" }
      answer "magazine", **yes
      assert_select "#guide_problems p", /account code/
      answer "magazine", magazine_code: "301", **yes
      answer "tiers", tiers: rows({ name: "NZ", price: "6" })
      assert_select "#guide_problems p", /account code/
      answer "tiers", tiers: rows({ name: "NZ", price: "6", code: "302" })
      answer "paying", pay_by: "card", payment_provider: "windcave", surcharge_percent: "2"
      assert_select "#guide_problems p", /surcharge's account/
      answer "paying", pay_by: "card", payment_provider: "windcave", surcharge_percent: "2", surcharge_code: "303"
      answer "tax", taxed: "no", currency: "NZD"
      assert_redirected_to "#{PATH}/accounts"
      answer "accounts", financial_year_end: "31 March", ledger_title: "books"
      assert_select "#guide_problems p", /month-day/
      assert_select "#guide_problems p", /must be in capitals/
      answer "accounts", financial_year_end: "03-31", ledger_title: "BOOKS"
      answer "donations", has_donations: "yes", fund_name: "Fund"
      assert_select "#guide_problems p", /account code/
      answer "donations", has_donations: "yes", fund_name: "Fund", fund_code: "304"
      answer "layout", layout: "Main"
      answer "emails"
      SetupGuide.new.questions.each do |question|
        get "#{PATH}/#{question}"
        assert_response :ok, question
        assert_no_match(/translation missing/i, response.body, question)
        assert_select "h1", 1, question
        css_select("input[type=text], textarea, select").each { |box| assert_select "label[for='#{box["id"]}']" unless box["id"].include?("NEW") }
      end
      create!
      assert_equal %w[301 303 304 03-31], %w[magazine.member_account_code surcharge_account_code donations.account_code financial_year_end].map { setting(_1) }
      assert_equal "302", MagazineTierRecord.first.current_account_code
      assert_equal "BOOKS", Radiant::Config["site.title"]
    end

    test "a site's own answers come back, and can be changed or turned off without losing anything" do
      begin_with
      the_rest
      create!
      news = RadiantReader::Group.create!(name: "News")
      area = MagazineTierRecord.create!(key: "nz", name: "NZ", price_per_copy: 35, current_account_code: "9", active: true, position: 1)
      { "newsletter_group_id" => news.id, "features.magazine?" => "true", "magazine.name" => "Mag", "magazine.member_pricing" => "tier", "bank_account" => "12-1", "tax_number" => "1", "tax_name" => "GST",
        "features.donations?" => "true", "donations.fund_name" => "Fund", "donations.account_code" => "8" }.each { |key, value| Radiant::Config["membership.#{key}"] = value.to_s }
      get "#{PATH}/check"
      assert_select "#guide_nothing"
      get "#{PATH}/tiers"
      assert_select "#guide_tiers_0_price[value='35.00']"
      get "#{PATH}/emails"
      assert_select "#guide_email_activation a[href*='/admin/readers/messages/']"

      answer "tiers", tiers: rows({ key: "nz", name: "Aotearoa", price: "36" }, { name: "Fiji", price: "50" })
      answer "newsletter", has_newsletter: "yes", newsletter_name: "Club News"
      answer "tax", taxed: "no", tax_name: "GST", tax_number: "1", currency: "NZD"
      get "#{PATH}/check"
      assert_equal ["New: Fiji, NZD 50.00", "NZ: name Aotearoa (now: NZ), price a year NZD 36.00 (now: NZD 35.00)"], lines("tiers")
      assert_equal ["Email newsletters: the group is called Club News (now: News)"], lines("newsletter")
      assert_equal ["Tax number: blank (now: 1)"], lines("tax")
      create!
      assert_equal ["Aotearoa", 36, "9"], area.reload.then { [_1.name, _1.price_per_copy.to_i, _1.current_account_code] }
      assert_equal "Club News", news.reload.name

      answer "newsletter", has_newsletter: "no"
      answer "magazine", has_magazine: "no"
      get "#{PATH}/check"
      assert_equal ["Email newsletters: no longer used. The Club News group stays, with the people in it"], lines("newsletter")
      assert_equal ["Magazine: off (now: on)"], lines("magazine")
      create!
      assert setting("newsletter_group_id").blank?
      assert RadiantReader::Group.exists?(news.id)
      assert_equal 2, MagazineTierRecord.count
    end
  end
end
