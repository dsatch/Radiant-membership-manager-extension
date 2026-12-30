require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/guide_answers"

module RadiantMembershipManager
  # Readers → Setup: what's missing, test emails, secretaries and opening
  # registration, once the guided setup has been gone through.
  class AdminSetupTest < ActionDispatch::IntegrationTest
    include AdminPages
    include GuideAnswers

    PATH = "/admin/readers/setup".freeze

    setup do
      ActionMailer::Base.deliveries.clear
      admin_sign_in
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: 100)
      Layout.create!(name: "Main", content: %(<r:content /><r:content part="signals" />))
    end
    teardown { Radiant::Config["reader.allow_registration?"] = "true" }

    def answer(question, **params) = put("#{GUIDE}/#{question}", params: { go: "next", **params })
    def setting(key) = Radiant::Config[key]
    def group(name) = RadiantReader::Group.find_by!(name:)
    def listed(id) = css_select("##{id} li").map { _1.text.squish }

    # Teams with a home page each, and coaches who share it.
    def set_up(publish: "yes")
      answer "organisation", name: "Example Growers"
      answer "contact", website: "https://growers.example.org", contact_email: "office@growers.example.org"
      answer "charge", charge: "free"
      answer "approval", approval: "no"
      answer "numbers", numbers: "no"
      answer "address", address: "magazine"
      answer "kinds", kinds: "one"
      answer "levels", rows: { "0" => { name: "Member" } }
      answer "groups", has_groups: "yes"
      answer "word-0", word: "Teams"
      answer "names-0", rows: { "0" => { name: "North" }, "1" => { name: "North coaches" }, "2" => { name: "South" } }
      answer "cards-0", rows: { "0" => { name: "North", home: "make" }, "1" => { name: "North coaches", home: "same", same: "name:North" }, "2" => { name: "South", home: "none" } }
      answer "about-0", friends: "no", officers: "yes", roles: %w[secretary], home_page: "public"
      answer "another-0", another: "no"
      answer "pages", publish: publish
      answer "newsletter", has_newsletter: "no"
      answer "layout", layout: "Main"
      answer "emails"
      post "#{GUIDE}/create"
      assert_redirected_to PATH, -> { css_select("#guide_problems").text }
      get PATH
      assert_response :ok
    end

    def reader(name, *groups)
      RadiantReader::Reader.create!(forename: name, surname: "Member", email: "#{name.downcase}@example.nz", password: "Rimu-2026", password_confirmation: "Rimu-2026",
                                    activated_at: Time.current).tap { |r| r.groups << groups }
    end

    test "Setup is first in the Readers menu" do
      get "/admin/readers/groups"
      assert_equal %w[Setup Readers Groups Messages Settings], css_select("#secondary_navigation a").first(5).map(&:text)
      assert_select "#navigation a[href='/admin/readers']", "Readers", "the tab itself still opens the readers"
    end

    test "a new site has only the guided setup to start" do
      get PATH
      assert_select "#registration_state", /closed|open/
      assert_select "#guided_setup button.main", "Start the guided setup"
      assert_select "#setup_later"
      assert_select "#setup_checks, #setup_open, #setup_test_emails, #setup_secretaries", 0
      get "#{PATH}/organisation"
      assert_response :not_found, "the old steps have gone"
    end

    test "registration opens once nothing's missing, and not before" do
      set_up
      assert_no_match(/translation missing/i, response.body)
      assert_equal ["growers.example.org", "Example Growers", "office@growers.example.org"], %w[site.host email.name email.address].map { setting(_1) }
      RadiantReader::Message.functional("password_reset").destroy
      get PATH
      assert_equal ["There's no password email yet. Change it"], listed("setup_missing")
      assert_select "#setup_missing a[href='#{GUIDE}/emails']"
      assert_select "#setup_open button", 0
      post "#{PATH}/open"
      refute SetupChecks.open?, "refused while something's missing"
      visitor = open_session
      visitor.get "/account/register"
      visitor.assert_response :forbidden

      answer "emails"
      post "#{GUIDE}/create"
      get PATH
      assert_select "#setup_ready"
      assert_equal [], listed("setup_suggestions")
      post "#{PATH}/open"
      assert SetupChecks.open?
      visitor.get "/account/register"
      visitor.assert_response :ok
      get PATH
      assert_select "#registration_state", /Registration is open/
      assert_select "#setup_opened"
      answer "contact", website: "https://growers.example.org", contact_email: "office@growers.example.org", phone: "07 123 4567"
      post "#{GUIDE}/create"
      assert SetupChecks.open?, "a change leaves it open"
    end

    test "each thing that's missing links to where it's put right" do
      set_up
      { "membership.name" => "organisation", "membership.website" => "contact", "membership.currency" => "settings" }.each do |key, place|
        was = setting(key)
        Radiant::Config.where(key:).update_all(value: "")
        Radiant::Config.initialize_cache
        assert_equal [place], SetupChecks.new.problems.map(&:first).uniq, key
        get PATH
        assert_select "#setup_missing a[href='#{place == "settings" ? "/admin/readers/settings/edit?section=membership" : "#{GUIDE}/#{place}"}']" unless place == "settings"
        assert_select "#setup_missing a", "Go to the settings" if place == "settings"
        Radiant::Config[key] = was
      end
      RadiantReader::Group.find(setting("membership.resigned_group_id")).update!(parent: group("Members"))
      assert_equal [["settings", "Resigned can't be below Members, because a subscription would then include it."]], SetupChecks.new.problems
    end

    test "what's worth a look: drafts, an insecure address and what the layout leaves out" do
      set_up publish: "no"
      assert_equal ["These home pages are still drafts, so members can't see them: Members and North. Go to the pages"], listed("setup_suggestions")
      Radiant::Config["membership.website"] = "http://growers.example.org"
      Radiant::Config["membership.back_office_emails"] = ""
      RadiantReader::Message.functional("welcome").destroy
      about = ->(content) { Layout.find_by!(name: "Main").update!(content:); get PATH; listed("setup_suggestions").grep(/The layout/).size }
      assert_equal 2, about.("<body><r:title /></body>")
      assert_equal 6, listed("setup_suggestions").size
      assert_equal 2, about.('<r:content part="sidebar" />'), "a part that isn't the page's own"
      assert_equal 1, about.("<body><r:content /></body>")
      assert_equal 1, about.('<r:content part="signals" />')
      assert_equal 0, about.('<r:content part="signals" /><r:content part="body" />')
      assert_equal 0, about.('<r:inside_layout name="Outer" />')
      assert_select "#setup_ready"
    end

    test "a new web address or email address goes into emails too, unless theirs was set apart" do
      set_up
      answer "contact", website: "https://www.example.com", contact_email: "hello@example.com", sender_email: "hello@example.com"
      post "#{GUIDE}/create"
      assert_equal ["www.example.com", "hello@example.com"], %w[site.host email.address].map { setting(_1) }
      Radiant::Config["site.host"] = "other.example.com"
      answer "contact", website: "https://www.example.org", contact_email: "hello@example.com", sender_email: "hello@example.com"
      post "#{GUIDE}/create"
      assert_equal "other.example.com", setting("site.host")
    end

    test "looking changes nothing" do
      set_up
      before = Radiant::Config.pluck(:key, :value).to_h.compact_blank
      get PATH
      assert_equal before, Radiant::Config.pluck(:key, :value).to_h.compact_blank
    end

    test "a test email goes to the administrator only" do
      set_up
      assert_select "#setup_test_emails button", 3
      SetupEmails::FUNCTIONS.each { post "#{PATH}/test_email", params: { function: _1, email: "someone@example.com" } }
      assert_equal [["admin@example.nz"]] * 3, ActionMailer::Base.deliveries.map(&:to)
      ActionMailer::Base.deliveries.each do |mail|
        assert_includes mail.body.decoded, "Example Growers"
        assert_includes mail.body.decoded, "growers.example.org"
        assert_no_match(/<r:|&lt;r:/, mail.body.decoded)
      end
      post "#{PATH}/test_email", params: { function: "invitation" }
      assert_response :not_found
    end

    test "an organisation's name is plain text in the drafts" do
      assert_includes SetupEmails.usual("activation", :body, "Oak & <r:title />"), "Oak &amp; &lt;r:title /&gt;"
    end

    test "a group's secretary is chosen once, from its members, and groups that share a home page share them" do
      set_up
      north, coaches = group("North"), group("North coaches")
      page = north.homepage
      assert_equal page, coaches.homepage
      assert_select "#setup_secretaries input[type=text]", 0, "nobody to choose yet"
      assert_select "#secretaries_waiting", /North and North coaches/
      assert_select "#secretaries_homeless", /South/
      cam = reader("Cam", coaches)
      sue = reader("Sue", group("South"))
      choose = ->(email) { post "#{PATH}/secretaries", params: { secretaries: { page.id => email } } }

      get PATH
      assert_select "#setup_secretaries label", "North and North coaches: secretary's email address"
      choose.("nobody@example.nz")
      assert_response :unprocessable_entity
      assert_select "#setup_secretaries .problems", /nobody is registered/
      assert_select "#secretary_#{page.id}[value='nobody@example.nz']"
      choose.(sue.email)
      assert_select "#setup_secretaries .problems", /Sue Member isn't in this group/
      choose.("CAM@example.nz")
      assert_redirected_to PATH
      [north, coaches].each { assert AdministeredGroups.allowed?(_1, cam) }
      assert_includes cam.reload.group_ids, setting("membership.secretary_group_id").to_i

      north.readers << sue
      choose.(sue.email)
      assert_equal cam.id.to_s, AdministeredGroups.home_page_fields(north)["secretary_reader_id"], "the secretary hands it on"
      get PATH
      assert_select "#setup_secretaries li a", "Cam Member"
    end

    test "administrators only" do
      delete "/admin/logout"
      reset!
      admin_sign_in("editor", admin: false)
      [-> { get PATH }, -> { post "#{PATH}/open" }, -> { post "#{PATH}/secretaries", params: { secretaries: {} } },
       -> { post "#{PATH}/test_email", params: { function: "activation" } }].each do |request|
        request.call
        assert_not_equal 200, response.status
      end
      assert_empty ActionMailer::Base.deliveries
    end
  end
end
