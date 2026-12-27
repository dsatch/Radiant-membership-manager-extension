require "rails/test_helper"
require_relative "../support/admin_pages"

module RadiantMembershipManager
  # The "Membership administration" section of the reader's settings page.
  class AdminSettingsTest < ActionDispatch::IntegrationTest
    include AdminPages

    setup { admin_sign_in }

    test "every membership setting is in one fieldset, each labelled" do
      keys = Settings::SECTIONS.values.flatten
      # But the one the marketplace shows with its own.
      assert_equal Organisation::SETTINGS.map(&:key).sort, (keys + Settings::MARKETPLACE_KEYS).sort
      assert_equal keys.size, keys.uniq.size
      keys.each { assert I18n.exists?("config.#{_1}"), "a label for #{_1}" }
    end

    test "an installed payment provider's own settings are with the payment ones" do
      get "/admin/reader_settings/edit", params: { section: "membership" }
      assert_select "input[name=?]", "config[testpay.sandbox?]", 0
      Radiant::Config.definitions["testpay.sandbox?"] = Radiant::Config::Definition.new(type: :boolean, default: false, notes: "No card is charged")
      OnlinePayments.register(:testpay, name: "Test Pay", settings: ["testpay.sandbox?"]) { :gateway }
      get "/admin/reader_settings/edit", params: { section: "membership" }
      assert_select "#membership_payments_and_printing input[type=checkbox][name=?]", "config[testpay.sandbox?]"
      assert_select "#membership_payments_and_printing .desc", "No card is charged"
      labels = css_select("#membership_payments_and_printing label").map(&:text)
      assert_equal labels.index("Payment Provider") + 1, labels.index { _1.match?(/testpay/i) || _1.match?(/sandbox/i) }, "under the provider"
      put "/admin/reader_settings", params: { config: { "testpay.sandbox?" => "1" } }
      follow_redirect!
      assert_select "span#testpay_sandbox_", "Yes"
    ensure
      OnlinePayments.providers.delete("testpay")
      Radiant::Config.definitions.delete("testpay.sandbox?")
    end

    test "each Edit opens only its section" do
      get "/admin/reader_settings/edit", params: { section: "membership" }
      assert_select "form.reader_settings fieldset", 10
      assert_select "#membership_administration fieldset", 10
      get "/admin/reader_settings/edit", params: { section: "reader" }
      assert_select "#membership_administration", 0
    end

    test "the settings page shows the membership settings, and the edit page has them in fieldsets" do
      Radiant::Config["membership.name"] = "Example Growers"
      Radiant::Config["membership.postal_address"] = "PO Box 1\nRotorua 3010"
      get "/admin/reader_settings"
      assert_response :success
      assert_select "#membership_settings h3", /Membership administration/
      assert_select "#membership_settings label", "Organisation Name"
      assert_select "#membership_settings span", "Example Growers"
      assert_select "#membership_settings span", /PO Box 1\s*Rotorua 3010/

      get "/admin/reader_settings/edit"
      assert_response :success
      assert_select "#reader_settings, form fieldset h3", /Registration/i
      assert_select "#membership_administration fieldset", 10
      assert_select "#membership_joining input[type=checkbox]", 2
      assert_select "#membership_organisation input[name='config[membership.name]'][value='Example Growers']"
      assert_select "#membership_organisation textarea[name='config[membership.postal_address]']", /PO Box 1\nRotorua 3010/
      assert_select "#membership_features input[type=checkbox][name='config[membership.features.magazine?]']"
      assert_select "#membership_payments_and_printing select[name='config[membership.payment_provider]']"
      assert_select "#membership_organisation span.desc", /full legal name|name/i
    end

    test "problems across settings are listed on the settings page" do
      Radiant::Config["membership.surcharge_percent"] = "2.3"
      Radiant::Config["membership.surcharge_account_code"] = ""
      get "/admin/reader_settings"
      assert_select "#membership_setting_problems li", /Card Surcharge Account can't be blank when there's a card surcharge/
      Radiant::Config["membership.surcharge_account_code"] = "6-1180"
      get "/admin/reader_settings"
      assert_select "#membership_setting_problems li", { text: /Card Surcharge Account/, count: 0 }
    end

    test "saving the section keeps several-line values and refuses what the checks reject" do
      put "/admin/reader_settings", params: { config: { "membership.postal_address" => "PO Box 1\nRotorua 3010",
                                                        "membership.surcharge_percent" => "2.3" } }
      assert_redirected_to "/admin/reader_settings"
      assert_equal "PO Box 1\nRotorua 3010", Radiant::Config["membership.postal_address"]

      put "/admin/reader_settings", params: { config: { "membership.website" => "example.org" } }
      assert_response :unprocessable_entity
      assert_select ".error, .warning, #error", /web address/ 
    end
  end
end
