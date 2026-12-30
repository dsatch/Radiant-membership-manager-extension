require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/guide_answers"
require_relative "../support/ledger"

module RadiantMembershipManager
  # The guided setup (Readers → Setup): a question at a time, and nothing
  # made until the end.
  class AdminSetupGuideTest < ActionDispatch::IntegrationTest
    include AdminPages
    include GuideAnswers

    PATH = "/admin/readers/setup/guide".freeze

    setup do
      ActionMailer::Base.deliveries.clear
      admin_sign_in
    end
    teardown { Radiant::Config["reader.allow_registration?"] = "true" }

    def answer(question, go: "next", **params) = put("#{PATH}/#{question}", params: { go:, **params })
    def setting(key) = Radiant::Config[key]
    def row(name, price = nil, **more) = { name:, price:, **more }
    # As a site might have it already, without the settings page's checks.
    def set(key, value)
      Settings::ConfigRow.find_or_initialize_by(key:).update!(value:)
      Radiant::Config.initialize_cache
    end

    # The groups' question, for the tests of the parts before it.
    def no_groups = answer("groups", has_groups: "no")
    def level(key) = LevelRecord.find_by!(key:)

    # Answers up to the levels, for a new organisation.
    def begin_with(charge: "website", approval: "no", kinds: "several")
      answer "organisation", name: "Example Growers", short_name: "Growers"
      answer "contact", website: "https://growers.example.org", contact_email: "office@growers.example.org"
      answer "charge", charge: charge
      answer "approval", approval: approval
      answer "numbers", numbers: "no"
      answer "address", address: "magazine"
      answer "kinds", kinds: kinds
      the_rest
    end

    def existing_level(key: "full", name: "Full member", price: 60, **more)
      LevelRecord.create!(key:, name:, annual_price: price, current_account_code: "200", advance_account_code: "820", kind: "level", position: 1, active: true, **more)
    end

    test "a new organisation is asked a question at a time, and everything is made at the end" do
      get "/admin/readers/setup"
      assert_select "#guided_setup form[action='#{PATH}'] button", "Start the guided setup"
      get PATH
      assert_redirected_to "#{PATH}/organisation"
      follow_redirect!
      assert_select "h1", "What's your organisation called?"
      assert_select "nav button[disabled]", 5, "the parts to come: there's no layout to choose yet"

      answer "organisation", name: "Example Growers", short_name: "Growers"
      assert_redirected_to "#{PATH}/contact"
      answer "contact", website: "https://growers.example.org", contact_email: "office@growers.example.org", postal_address: "PO Box 1\r\nTown"
      assert_redirected_to "#{PATH}/charge"
      answer "charge", charge: "website"
      assert_redirected_to "#{PATH}/approval"
      answer "approval", approval: "yes"
      answer "numbers", numbers: "no"
      answer "address", address: "magazine"
      assert_redirected_to "#{PATH}/kinds"
      answer "kinds", kinds: "several"
      assert_redirected_to "#{PATH}/levels"
      follow_redirect!
      assert_select "h1", "How many levels?"
      assert_select "[data-setup-guide-target=rows] .row", 2
      answer "levels", rows: { "0" => row("Student", "20"), "1" => row("Standard", "$60.50", description: "One household"), "new0" => row("Business", "1,150") }
      assert_redirected_to "#{PATH}/extra"
      answer "extra", extra: "yes", extra_name: "Admin fee", extra_price: "5"
      assert_redirected_to "#{PATH}/groups"
      no_groups
      assert_redirected_to "#{PATH}/newsletter"
      the_rest
      get "#{PATH}/emails"
      answer "emails"
      assert_redirected_to "#{PATH}/magazine"

      assert setting("membership.name").blank?, "nothing's saved yet"
      assert_equal 0, LevelRecord.count
      get "#{PATH}/check"
      assert_select "#guide_check_levels li", 3
      assert_select "#guide_check_levels li", "Business, NZD 1150.00"
      assert_select "#guide_check_extra li", "Admin fee, NZD 5.00"
      assert_select "#guide_check_charge li", "People pay on the website"
      assert_select "#guide_check_approval li", "New members need approval: on"
      assert_select "#guide_example tfoot td", "NZD 25.00"

      post "#{PATH}/create"
      assert_redirected_to "/admin/readers/setup"
      assert_equal "Done: 4 membership levels and charges and 5 groups made, and your settings saved. This page shows what's left to do.", flash[:notice]
      assert_equal ["Example Growers", "Growers", "PO Box 1\nTown", "office@growers.example.org", "office@growers.example.org"],
                   %w[name short_name postal_address sender_email back_office_emails].map { setting("membership.#{_1}") }
      assert_equal [true, true, true], %w[take_payments? new_members_need_approval? features.levels?].map { setting("membership.#{_1}") }
      assert_equal %w[student standard business admin-fee], LevelRecord.ordered.pluck(:key)
      assert_equal [60.5, "One household", "level", false, "-"], level("standard").then { [_1.annual_price.to_f, _1.description, _1.kind, _1.required, _1.current_account_code] }
      assert_equal ["add_on", true], level("admin-fee").then { [_1.kind, _1.required] }
      assert_equal ["growers.example.org", "Example Growers"], [setting("site.host"), setting("email.name")]
      assert_equal false, setting("reader.allow_registration?"), "registration stays closed"
      assert_equal 65.5, Pricing.new.calculator.quote(term: Term.year(2027), level: "standard").total.to_f
      assert_equal 0, SetupAnswers.count
      assert_empty SetupChecks.new.problems.select { |place, _| %w[organisation contact levels settings].include?(place) }

      post "#{PATH}/create"
      assert_equal 4, LevelRecord.count, "pressed twice"
      assert_empty ActionMailer::Base.deliveries
    end

    test "a free organisation with one kind of membership has fewer questions" do
      begin_with charge: "free", kinds: "one"
      assert_redirected_to "#{PATH}/levels"
      follow_redirect!
      assert_select "h1", "What's your membership called?"
      assert_select ".row input", 2, "no price"
      assert_select "#guide_count, #guide_example", 0
      answer "levels", rows: { "0" => row("Member") }
      assert_redirected_to "#{PATH}/groups"
      no_groups
      post "#{PATH}/create"
      assert_equal [["member", 0]], LevelRecord.pluck(:key, :annual_price).map { [_1, _2.to_i] }
      assert_equal [false, false], %w[take_payments? features.levels?].map { setting("membership.#{_1}") }
      assert_equal 0, Pricing.new.calculator.quote(term: Term.year(2027), level: nil).total.to_i
    end

    test "a question that isn't answered says why, and keeps what was typed" do
      answer "organisation", name: " ", short_name: "Growers"
      assert_response :unprocessable_entity
      assert_select "#guide_problems p", "Type your organisation's name."
      assert_select "body.reversed", 0, "not in Radiant's dark editing colours"
      assert_select "#guide_short_name[value=Growers]"
      answer "organisation", name: "Example Growers"
      answer "contact", website: "growers", contact_email: ""
      assert_select "#guide_problems p", 2
      assert_select "#guide_website[value=growers]"
      answer "contact", website: "https://growers.example.org", contact_email: "office@growers.example.org"
      answer "charge"
      assert_select "#guide_problems p", "Choose one to go on."
      answer "charge", charge: "invoice"
      answer "approval", approval: "no"
      answer "numbers", numbers: "no"
      answer "address", address: "magazine"
      answer "kinds", kinds: "several"

      { [row("Student", "20"), row("", "5")] => /Give every level a name/, [row("Student", "20"), row("student", "5")] => /called student|called Student/,
        [row("Student", "20"), row("Other", "lots")] => /Give every level a price/, [row("Student", "20"), row("Other", "")] => /Give every level a price/,
        [row("Student", "20"), row("Other", "-5")] => /Give every level a price/ }.each do |rows, message|
        answer "levels", rows: rows.each_with_index.to_h { |r, i| [i.to_s, r] }
        assert_response :unprocessable_entity
        assert_select "#guide_problems p", message
      end
      answer "levels", rows: { "0" => row("Student", "20"), "1" => row("Other", "0") }
      answer "extra", extra: "yes", extra_name: "Student", extra_price: "0"
      assert_select "#guide_problems p", 2
      assert_equal 0, LevelRecord.count
    end

    test "back and the parts keep what was typed, and nothing ahead can be jumped to" do
      get "#{PATH}/check"
      assert_redirected_to "#{PATH}/organisation"
      answer "organisation", name: "Example Growers"
      answer "contact", go: "back", website: "half typed"
      assert_redirected_to "#{PATH}/organisation"
      get "#{PATH}/contact"
      assert_select "#guide_website[value='half typed']"
      answer "contact", go: "check", website: "https://growers.example.org", contact_email: "office@growers.example.org"
      assert_redirected_to "#{PATH}/charge", "as far as they've got"
      answer "charge", go: "organisation", charge: "free"
      assert_redirected_to "#{PATH}/organisation"
      get PATH
      assert_redirected_to "#{PATH}/approval", "where they'd got to"
      post "#{PATH}/create"
      assert_redirected_to "#{PATH}/approval"

      get "/admin/readers/setup"
      assert_select "#guided_setup button", "Carry on with the guided setup"
      post "#{PATH}/forget"
      assert_equal 0, SetupAnswers.count
      get "#{PATH}/charge"
      assert_redirected_to "#{PATH}/organisation"
      get "#{PATH}/nonsense"
      assert_response :not_found
    end

    test "changing an earlier answer drops the questions it no longer calls for" do
      begin_with
      answer "levels", rows: { "0" => row("Student", "20"), "1" => row("Standard", "60") }
      answer "extra", extra: "yes", extra_name: "Admin fee", extra_price: "5"
      answer "charge", charge: "free"
      answer "kinds", kinds: "one"
      no_groups
      get "#{PATH}/check"
      assert_select "#guide_check_levels li", "Student"
      assert_select "#guide_check_extra", 0
      post "#{PATH}/create"
      assert_equal [["Student", 0]], LevelRecord.pluck(:name, :annual_price).map { [_1, _2.to_i] }
    end

    test "a site that's set up starts from what it has, and can add to it or change it" do
      { "name" => "Example Growers", "website" => "http://localhost:3000", "contact_email" => "office@example.org", "sender_email" => "noreply@example.org",
        "features.levels?" => "true", "new_members_need_approval?" => "true" }.each { |key, value| set("membership.#{key}", value) }
      existing_level
      already_settled
      set "membership.members_group_id", RadiantReader::Group.create!(name: "Members").id.to_s
      fee = LevelRecord.create!(key: "admin", name: "Admin levy", annual_price: 7, current_account_code: "201", kind: "add_on", required: true, position: 2, active: true)
      before = LevelRecord.ordered.map(&:attributes)

      get PATH
      assert_redirected_to "#{PATH}/organisation"
      follow_redirect!
      assert_select "#guide_name[value='Example Growers']"
      get "#{PATH}/check"
      assert_redirected_to "#{PATH}/levels", "several levels are on, and there's one"
      follow_redirect!
      assert_select "h1", "Your membership levels"
      assert_select "#guide_rows_0_name[value='Full member']"
      assert_select "#guide_rows_0_price[value='60.00']"
      full = { key: "full", name: "Full member", description: "", price: "60" }
      answer "levels", rows: { "0" => full, "1" => row("Full member", "10") }
      assert_select "#guide_problems p", /More than one is called Full member/
      answer "levels", rows: { "0" => full, "1" => row("Admin levy", "10") }
      assert_select "#guide_problems p", /called Admin levy already/
      answer "levels", rows: { "0" => full.merge(key: "nonsense"), "1" => row("Student", "20") }
      get "#{PATH}/check"
      assert_select ".part", 1, "only what's new"
      assert_select "#guide_example tfoot td", "NZD 67.00"
      post "#{PATH}/create"
      assert_equal before, LevelRecord.where.not(key: "student").ordered.map(&:attributes)
      assert_equal ["200", "820", 3], level("student").then { [_1.current_account_code, _1.advance_account_code, _1.position] }, "the accounts the others use"
      assert_equal %w[http://localhost:3000 noreply@example.org], %w[website sender_email].map { setting("membership.#{_1}") }
      assert setting("membership.back_office_emails").blank?, "left as it was"

      get "#{PATH}/check"
      assert_select "#guide_nothing"
      answer "levels", rows: { "0" => full.merge(price: ""), "1" => { key: "student", name: "Student", price: "20" } }
      assert_select "#guide_problems p", /Give every level a price/
      answer "levels", rows: { "0" => full, "1" => { key: "student", name: "Learner", description: "At school", price: "15.50" } }
      get "#{PATH}/check"
      assert_equal ["Student: name Learner (now: Student), description At school (now: blank), price a year NZD 15.50 (now: NZD 20.00)"], css_select("#guide_check_levels li").map { _1.text.squish }
      assert_equal "Student", level("student").name, "not until it's agreed to"
      level("full").update!(annual_price: 65)
      post "#{PATH}/create"
      assert_match "1 change made", flash[:notice]
      assert_equal ["Learner", "At school", 15.5, "200"], level("student").then { [_1.name, _1.description, _1.annual_price.to_f, _1.current_account_code] }
      assert_equal 65, level("full").annual_price, "changed elsewhere since, so it's left"
      get "#{PATH}/check"
      assert_select "#guide_nothing"
      assert_select "#guide_create button.next", "Finish"
      answer "charge", charge: "free"
      assert_select "#guide_problems p", /Your levels have prices/
      answer "charge", charge: "website"
      answer "kinds", kinds: "one"
      assert_select "#guide_problems p", /You have 2 levels already/
      assert fee.reload.active
    end

    test "a charge that's added to every membership is shown, and its price can be changed" do
      existing_level
      already_settled
      set "membership.members_group_id", RadiantReader::Group.create!(name: "Members").id.to_s
      fee = LevelRecord.create!(key: "admin-levy", name: "Admin levy", annual_price: 30, current_account_code: "201", kind: "add_on", required: true, position: 2, active: true)
      answer "organisation", name: "Example Growers"
      answer "contact", website: "https://growers.example.org", contact_email: "office@growers.example.org"
      answer "charge", charge: "website"
      answer "approval", approval: "no"
      answer "numbers", numbers: "no"
      answer "address", address: "magazine"
      answer "kinds", kinds: "one"
      get "#{PATH}/extra"
      assert_select "h1", "What's added to every membership?"
      assert_select "label[for=guide_extra_there_#{fee.id}]", "Admin levy, how much a year?"
      assert_select "#guide_extra_there_#{fee.id}[value='30.00']"
      assert_select "#guide_example tr[data-which=there-#{fee.id}]", /Admin levy/

      answer "extra", extra: "yes", extra_name: "admin levy", extra_price: "25", extra_there: { "admin-levy" => "30" }
      assert_select "#guide_problems p", /You have admin levy already. Change its price above/
      answer "extra", extra: "no", extra_there: { "admin-levy" => "lots" }
      assert_select "#guide_problems p", /Admin levy: type how much/
      answer "extra", extra: "no", extra_there: { "admin-levy" => "25" }
      get "#{PATH}/check"
      assert_select "#guide_check_extra li", "Admin levy, now NZD 25.00 (was NZD 30.00)"
      assert_select "#guide_example tfoot td", "NZD 85.00"
      assert_equal 30, fee.reload.annual_price, "not until it's agreed to"
      post "#{PATH}/create"
      assert_redirected_to "/admin/readers/setup"
      assert_equal [25, "201", true], fee.reload.then { [_1.annual_price.to_i, _1.current_account_code, _1.active] }
      assert_equal 2, LevelRecord.count
      get "#{PATH}/extra"
      assert_select "#guide_extra_there_#{fee.id}[value='25.00']"
    end

    test "saying people pay doesn't price the free levels a site has, and says so" do
      begin_with
      existing_level(price: 0)
      SetupAnswers.destroy_all
      get "#{PATH}/charge"
      assert_redirected_to "#{PATH}/organisation"
      begin_with charge: "invoice", kinds: "one"
      answer "extra", extra: "no"
      no_groups
      get "#{PATH}/check"
      assert_select "#guide_still_free", /are free, and stay free/
      post "#{PATH}/create"
      assert_equal 0, level("full").annual_price
    end

    test "an open site stays open" do
      set("membership.website", "https://growers.example.org")
      RadiantReader::Message.create!(subject: "Activate", body: "<r:recipient:activation_url />", function_id: "activation")
      assert SetupChecks.open?
      begin_with kinds: "one"
      answer "levels", rows: { "0" => row("Member", "10") }
      answer "extra", extra: "no"
      no_groups
      post "#{PATH}/create"
      assert_equal 1, LevelRecord.count
      assert SetupChecks.open?
    end

    test "if anything fails, nothing is made and the answers are kept" do
      begin_with kinds: "one"
      answer "levels", rows: { "0" => row("Member", "10") }
      answer "extra", extra: "no"
      no_groups
      wrong = [["levels", "went wrong"]]
      original = Levels.method(:errors)
      Levels.define_singleton_method(:errors) { |*, **| wrong }
      begin
        post "#{PATH}/create"
      ensure
        Levels.define_singleton_method(:errors, original)
      end
      assert_response :unprocessable_entity
      assert_select "#guide_problems p", "levels went wrong"
      assert_equal 0, LevelRecord.count
      assert setting("membership.name").blank?
      assert_equal 1, SetupAnswers.count
    end

    test "account codes are asked for only with an accounting system that can be used" do
      begin_with kinds: "one"
      get "#{PATH}/levels"
      assert_select "[data-field=code]", 0
      Accounting.use(Ledger.new)
      get "#{PATH}/levels"
      assert_select "[data-setup-guide-target=rows] [data-field=code]", 1
      answer "levels", rows: { "0" => row("Member", "10") }
      assert_select "#guide_problems p", /account code/
      answer "levels", rows: { "0" => row("Member", "10", code: "4-100") }
      answer "extra", extra: "no"
      no_groups
      post "#{PATH}/create"
      assert_equal "4-100", level("member").current_account_code

      answer "approval", approval: "yes"
      answer "numbers", numbers: "no"
      answer "address", address: "magazine"
      answer "charge", charge: "invoice"
      get "#{PATH}/check"
      assert_select "#guide_check_approval li", "New members need approval: on (now: off)"
      assert_select "#guide_check_charge li", "People pay, and you send them an invoice"
    ensure
      Accounting.reset!
    end

    test "the rules page is chosen from the site's published pages" do
      home = Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: 100)
      about = Page.create!(title: "About us", slug: "about", breadcrumb: "About us", status_id: 100, parent: home)
      Page.create!(title: "Rules <b>", slug: "rules", breadcrumb: "Rules", status_id: 100, parent: about)
      Page.create!(title: "Old rules", slug: "old", breadcrumb: "Old", status_id: 1, parent: home)
      get "#{PATH}/find-pages", params: { q: "rule" }
      assert_select "option[value='/about/rules/']", "About us › Rules <b>"
      assert_select "option", 2
      get "#{PATH}/find-pages", params: { q: "%" }
      assert_select "option", 0
      begin_with
      { "/nowhere/" => /no published page at \/nowhere/, "/old/" => /no published page/, "rules" => /must be a page on this site/ }.each do |path, message|
        answer "approval", approval: "no", rules_path: path
        assert_select "#guide_problems p", message
      end
      answer "approval", approval: "no", rules_path: "/about/rules/"
      assert_response :see_other
    end

    test "who has to give a postal address, whatever people pay" do
      %w[free invoice].each do |charge|
        SetupAnswers.destroy_all
        answer "organisation", name: "Club"
        answer "contact", website: "https://club.example.org", contact_email: "office@club.example.org"
        answer "charge", charge: charge
        answer "approval", approval: "no"
        answer "numbers", numbers: "no"
        assert_redirected_to "#{PATH}/address"
        answer "address"
        assert_response :unprocessable_entity
        answer "address", address: "always"
        assert_redirected_to "#{PATH}/kinds"
        assert_equal "always", SetupGuide.new.settings["membership.address_needed"]
      end
    end

    test "the pages have no missing words, and their script and styles" do
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: 100)
      begin_with
      answer "levels", rows: { "0" => row("Student <i>", "20"), "1" => row("Standard", "60") }
      answer "extra", extra: "yes", extra_name: "Admin fee", extra_price: "5"
      answer "groups", has_groups: "yes"
      answer "word-0", word: "Branches"
      answer "names-0", rows: { "0" => { name: "North" }, "1" => { name: "South" } }
      answer "cards-0", rows: { "0" => { name: "North", home: "none" }, "1" => { name: "South", home: "make", levy: "5" } }
      answer "about-0", main: "yes", friends: "yes", officers: "yes", roles: %w[secretary]
      answer "another-0", another: "no"
      assert_equal 24, SetupGuide.new.questions.size
      SetupGuide.new.questions.each do |question|
        get "#{PATH}/#{question}"
        assert_response :ok, question
        assert_no_match(/translation missing/i, response.body, question)
        assert_select "h1", 1, question
        first = css_select("button[type=submit][form=guide_form], #guide_form button[type=submit]").first
        assert_equal "next", first["value"], "what Return presses"
        assert_select "head link[href*='admin/setup_guide']", 1
        css_select("input[type=text], textarea, select").each { |box| assert_select "label[for='#{box["id"]}']" unless box["id"].include?("NEW") || box["aria-label"] }
        assert_select "body.reversed", 0
      end
      assert_match "controllers/setup_guide_controller", css_select("script[type=importmap]").text
      assert_select "#guide_check_levels li", "Student <i>, NZD 20.00"
    end

    test "administrators only" do
      delete "/admin/logout"
      reset!
      admin_sign_in("editor", admin: false)
      [-> { get PATH }, -> { get "#{PATH}/organisation" }, -> { get "#{PATH}/find-pages", params: { q: "home" } },
       -> { answer("organisation", name: "Mine") }, -> { post "#{PATH}/create" }, -> { post "#{PATH}/forget" }].each do |request|
        request.call
        assert_not_equal 200, response.status
        assert_no_match(/setup\/guide\//, response.location.to_s)
      end
      assert_equal 0, SetupAnswers.count
    end
  end
end
