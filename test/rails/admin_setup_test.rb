require "rails/test_helper"
require_relative "../support/admin_pages"

module RadiantMembershipManager
  # The setup wizard, Readers → Setup: a new organisation from an empty
  # site to open registration, and that it leaves alone what's there.
  class AdminSetupTest < ActionDispatch::IntegrationTest
    include AdminPages

    PATH = "/admin/readers/setup".freeze

    setup do
      ActionMailer::Base.deliveries.clear
      admin_sign_in
      Layout.create!(name: "Site", content: "<html><body><r:content /></body></html>")
    end
    teardown { Radiant::Config["reader.allow_registration?"] = "true" }

    test "Setup is first in the Readers menu" do
      get "/admin/readers/groups"
      assert_equal %w[Setup Readers Groups Messages Settings], css_select("#secondary_navigation a").first(5).map(&:text)
      assert_select "#navigation a[href='/admin/readers']", "Readers", "the tab itself still opens the readers"
    end

    def save(step, **params) = put("#{PATH}/#{step}", params:)
    def setting(key) = Radiant::Config[key]
    def group(name) = RadiantReader::Group.find_by(name:)
    def wizard = SetupWizard.new

    def organisation_step(**changes)
      save "organisation", config: { "membership.name" => "Example Growers", "membership.short_name" => "Growers",
                                     "membership.website" => "https://growers.example.org", "membership.contact_email" => "office@growers.example.org",
                                     "membership.sender_email" => "office@growers.example.org" }.merge(changes)
    end

    def features_step(**on)
      save "features", config: SetupWizard::KEYS["features"].grep(/\?\z/).to_h { [_1, on.key?(_1[/(\w+)\?/, 1].to_sym) ? "1" : "0"] }
    end

    def groups_step(names: "North\nSouth\n", heading: "Branches", **choices)
      rows = SetupGroups.new.rows.to_h { |row| [row.kind, { choice: row.choice, name: row.name }] }
      save "groups", groups: rows.merge(choices.transform_keys(&:to_s)), heading:, names:
    end

    def level(**changes)
      { key: "full", name: "Full member", annual_price: "60", current_account_code: "200", kind: "level", position: "1", active: "1" }.merge(changes)
    end

    def prices_step(levels: { new_0: level }, levies: levy_params)
      save "prices", levels:, levies:, config: { "membership.tax_name" => "GST" }
    end

    def levy_params(north: "15", south: "0")
      { group("North").id => { annual_levy: north, current_account_code: "210" }, group("South").id => { annual_levy: south, current_account_code: "210" } }
    end

    def emails_step(**messages)
      drafts = SetupEmails.new.drafts.to_h { |d| [d.function, { subject: d.subject, body: d.body }] }
      save "emails", config: { "reader.layout" => "Site" }, messages: drafts.merge(messages.transform_keys(&:to_s))
    end

    def set_up
      organisation_step
      features_step(levels: true)
      groups_step
      prices_step
      save "payments", config: { "membership.bank_account" => "00-0000-0000000-00" }
      emails_step
    end

    test "a new organisation is set up step by step, and registration opens only at the end" do
      get PATH
      assert_response :ok
      assert_select "#setup_steps tbody tr", 8
      assert_select "#registration_state", /closed/
      refute wizard.ready?

      organisation_step
      assert_redirected_to "#{PATH}/features"
      assert_equal "Example Growers", setting("membership.name")
      assert_equal ["growers.example.org", "Example Growers", "office@growers.example.org"], %w[site.host email.name email.address].map { setting(_1) }
      assert_equal false, setting("reader.allow_registration?"), "closed from the first save"

      features_step(levels: true, group_friends: true)
      assert RadiantMembershipManager.organisation.levels?
      refute RadiantMembershipManager.organisation.magazine?

      groups_step
      assert_redirected_to "#{PATH}/prices"
      %w[members secretary newsletter non_members past_members non_renewed_members resigned].each do |kind|
        assert RadiantReader::Group.exists?(id: setting("membership.#{kind}_group_id")), kind
      end
      assert setting("membership.roles_group_id").blank?
      assert_equal [group("Members").id, group("Branches").id], group("North").ancestor_ids
      assert_nil group("Newsletter").parent

      get "#{PATH}/prices"
      assert_response :ok
      assert_select "#setup_levies tbody tr", 2
      assert_select "#setup_example", 0
      prices_step
      assert_redirected_to "#{PATH}/payments"
      assert_equal [15, 0], [group("North"), group("South")].map { |g| SubscriptionGroupRecord.find_by!(group_id: g.id).annual_levy.to_i }
      get "#{PATH}/prices"
      assert_select "#setup_example tr", 3
      assert_select "#setup_example", /75\.00/

      save "payments", config: { "membership.bank_account" => "00-0000-0000000-00" }
      get "#{PATH}/open"
      assert_select "#setup_missing li", 3
      post "#{PATH}/open"
      refute SetupWizard.open?, "refused while something's missing"

      emails_step
      assert_redirected_to "#{PATH}/officers"
      assert_equal 3, RadiantReader::Message.where(function_id: SetupEmails::FUNCTIONS).count
      refute SetupWizard.open?, "an activation email doesn't open it"
      visitor = open_session
      visitor.get "/account/register"
      visitor.assert_response :forbidden

      get "#{PATH}/open"
      assert_select "#setup_ready"
      post "#{PATH}/open"
      assert SetupWizard.open?
      visitor.get "/account/register"
      visitor.assert_response :ok
      get PATH
      assert_select "#registration_state", /open/
    end

    test "every step's page shows on an empty site and on one that's set up" do
      2.times do
        SetupWizard::STEPS.each do |step|
          get "#{PATH}/#{step}"
          assert_response :ok, step
          assert_no_match(/translation missing/i, response.body, step)
        end
        set_up
      end
      get "#{PATH}/nonsense"
      assert_response :not_found
    end

    test "the steps look like the reader settings" do
      get "#{PATH}/emails"
      assert_select "head link[rel=stylesheet][href*='admin/reader']", 1
      assert_select "body.reversed.setup_wizard form#setup_form.reader_settings"
      assert_select "p input.textbox#message_subject_activation:not([style])"
      assert_select "p textarea.textarea#message_body_activation:not([style])"
    end

    test "looking changes nothing, and a site that's open stays open" do
      set_up
      Radiant::Config["reader.allow_registration?"] = "true"
      before = Radiant::Config.pluck(:key, :value).to_h
      SetupWizard::STEPS.each { |step| get "#{PATH}/#{step}" }
      assert_equal before.compact_blank, Radiant::Config.pluck(:key, :value).to_h.compact_blank
      organisation_step("membership.phone" => "07 123 4567")
      assert SetupWizard.open?
    end

    test "each step's form saves as a browser sends it" do
      send_step = lambda do |step, changes = {}|
        get "#{PATH}/#{step}"
        submit_form("#setup_form", changes)
        assert_redirected_to %r{#{PATH}/}, -> { "#{step}: #{css_select('#setup_errors li').map(&:text).join('; ')}" }
      end
      send_step.("organisation", "config[membership.name]" => "Example Growers", "config[membership.website]" => "https://growers.example.org",
                                 "config[membership.sender_email]" => "office@growers.example.org")
      send_step.("features")
      send_step.("groups", "names" => "North")
      send_step.("prices", "levels[new_0][key]" => "full", "levels[new_0][name]" => "Full", "levels[new_0][annual_price]" => "60",
                           "levels[new_0][current_account_code]" => "200")
      %w[payments emails officers].each { |step| send_step.(step) }
      assert wizard.ready?, wizard.problems.inspect
      assert_equal 1, LevelRecord.count
      2.times { %w[organisation features groups prices payments emails officers].each { |step| send_step.(step) } }
      assert wizard.ready?
    end

    test "what's there already is kept" do
      members = RadiantReader::Group.create!(name: "Our members")
      north = RadiantReader::Group.create!(name: "North", parent: members)
      Radiant::Config["membership.members_group_id"] = members.id.to_s
      Radiant::Config["site.host"] = "www.example.org"
      message = RadiantReader::Message.create!(subject: "Ours", body: "Go <r:recipient:activation_url />", function_id: "activation")
      organisation_step
      assert_equal "www.example.org", setting("site.host")
      groups_step(heading: "", names: "north\nEast", members: { choice: "new", name: "Members" })
      assert_equal members.id.to_s, setting("membership.members_group_id").to_s
      assert_nil group("Members")
      assert_equal [north, group("East")], members.reload.children.to_a.sort_by(&:id)
      emails_step(activation: { subject: "Other", body: "Other" })
      assert_equal ["Ours"], RadiantReader::Message.where(function_id: "activation").pluck(:subject)
      assert_equal message, RadiantReader::Message.functional("activation")
    end

    test "a group that's there can be chosen, once" do
      friends = RadiantReader::Group.create!(name: "Supporters")
      groups_step(members: { choice: friends.id, name: "" }, secretary: { choice: friends.id, name: "" })
      assert_response :unprocessable_entity
      assert_select "#setup_errors li", /Supporters is chosen for more than one job/
      assert setting("membership.members_group_id").blank?
      groups_step(members: { choice: friends.id, name: "" })
      assert_equal friends.id.to_s, setting("membership.members_group_id").to_s
    end

    test "a step with a mistake saves nothing, and shows what was typed" do
      assert_no_difference(-> { RadiantReader::Group.count }) { groups_step(members: { choice: "", name: "" }, names: "West") }
      assert_response :unprocessable_entity
      assert_select "#setup_errors li", 1
      assert_select "textarea[name=names]", /West/
      assert setting("membership.members_group_id").blank?

      organisation_step("membership.website" => "not a web address")
      assert_response :unprocessable_entity
      assert setting("membership.name").blank?
      assert_select "input[name='config[membership.website]'][value='not a web address']"

      groups_step
      assert_no_difference(-> { LevelRecord.count }) { prices_step(levies: levy_params(north: "-4")) }
      assert_response :unprocessable_entity
      assert_select "#setup_errors li", /North needs a levy/
      assert_select "input[value='Full member']"
    end

    test "groups the re-apply button looks after can't be below the members group" do
      members = RadiantReader::Group.create!(name: "Members")
      inside = RadiantReader::Group.create!(name: "News", parent: members)
      groups_step(newsletter: { choice: inside.id, name: "" })
      assert_response :unprocessable_entity
      assert_select "#setup_errors li", /Newsletter can't be below Members/
    end

    test "only a step's own settings are saved there" do
      save "features", config: { "membership.features.levels?" => "1", "admin.title" => "Mine", "reader.allow_registration?" => "1" }
      refute_equal "Mine", setting("admin.title")
      refute SetupWizard.open?
    end

    test "an email must keep its link, and one cleared isn't made" do
      organisation_step
      emails_step(activation: { subject: "Hi", body: "No link" })
      assert_response :unprocessable_entity
      assert_equal 0, RadiantReader::Message.count
      emails_step(welcome: { subject: "", body: "" })
      assert_equal %w[activation password_reset], RadiantReader::Message.pluck(:function_id).sort
    end

    test "the last step says what the layout doesn't show" do
      set_up
      about = ->(content) { Layout.find_by!(name: "Site").update!(content:); get "#{PATH}/open"; css_select("#setup_suggestions li").map(&:text).grep(/: The layout/).size }
      assert_equal 2, about.("<body><r:title /></body>")
      assert_equal 2, about.('<r:content part="sidebar" />'), "a part that isn't the page's own"
      assert_equal 1, about.("<body><r:content /></body>")
      assert_equal 1, about.('<r:content part="signals" />')
      assert_equal 0, about.('<r:content part="signals" /><r:content part="body" />')
      assert_equal 0, about.('<r:inside_layout name="Outer" />')
      assert_select "#setup_ready"
    end

    test "an organisation's name is plain text in the drafts" do
      organisation_step("membership.name" => "Oak & <r:title />")
      body = SetupEmails.new.drafts.first.body
      assert_includes body, "Oak &amp; &lt;r:title /&gt;"
    end

    test "a test email goes to the administrator only" do
      set_up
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

    test "a group's home page and secretary are set, once, from its members" do
      set_up
      home = Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: 100)
      page = Page.create!(title: "North", slug: "north", breadcrumb: "North", status_id: 1, parent: home)
      ann = RadiantReader::Reader.create!(forename: "Ann", surname: "Member", email: "ann@example.nz", password: "Rimu-2026",
                                          password_confirmation: "Rimu-2026")
      north = group("North")
      officers = ->(**row) { save "officers", officers: { north.id => row } }

      officers.(path: "/nowhere", email: "")
      assert_select "#setup_errors li", %r{no page at /nowhere}
      officers.(path: "", email: "ann@example.nz")
      assert_select "#setup_errors li", /home page before/
      officers.(path: "/north", email: "ann@example.nz")
      assert_select "#setup_errors li", /isn't in this group/
      assert_nil north.reload.homepage

      ann.groups << north
      officers.(path: "https://growers.example.org/north/", email: "ANN@example.nz")
      assert_redirected_to "#{PATH}/open"
      assert_equal page, north.reload.homepage
      assert AdministeredGroups.allowed?(north, ann)
      assert_includes ann.reload.group_ids, group("Secretaries").id

      officers.(path: "/", email: "admin@example.nz")
      assert_equal page, north.reload.homepage
      assert_equal ann.id.to_s, AdministeredGroups.home_page_fields(north)["secretary_reader_id"]
    end

    test "administrators only" do
      delete "/admin/logout"
      reset!
      admin_sign_in("editor", admin: false)
      [-> { get PATH }, -> { get "#{PATH}/organisation" }, -> { organisation_step }, -> { post "#{PATH}/open" },
       -> { post "#{PATH}/test_email", params: { function: "activation" } }].each do |request|
        request.call
        assert_not_equal 200, response.status
      end
      assert setting("membership.name").blank?
      assert_empty ActionMailer::Base.deliveries
    end
  end
end
