require "rails/test_helper"

module RadiantMembershipManager
  # The membership.* settings in Radiant: their definitions, their checks
  # on the Settings screen, and their defaults, stored once where a site
  # doesn't have them.
  class SettingsTest < ActiveSupport::TestCase
    def definition(key) = Radiant::Config.definitions.fetch(key)

    # Whether Radiant accepts the value: it saves a setting when it's set,
    # and refuses one that doesn't pass its definition's checks.
    def accepts?(key, value)
      Radiant::Config.find_or_initialize_by(key:).value = value
      true
    rescue ActiveRecord::RecordInvalid
      false
    end

    test "every setting is defined, described and marked as the membership manager's" do
      Organisation::SETTINGS.each do |s|
        d = definition(s.key)
        assert_equal "radiant_membership_manager", d.definer, s.key
        assert_equal s.description, d.notes, s.key
      end
      assert definition("membership.features.levels?").boolean?
      assert_equal Organisation::MAGAZINE_PRICING, definition("membership.magazine.member_pricing").selection.map(&:last)
    end

    test "the Settings screen refuses values the organisation would reject" do
      refute accepts?("membership.website", "not a web address")
      assert accepts?("membership.website", "https://www.example.org")
      refute accepts?("membership.sender_email", "nobody")
      refute accepts?("membership.secretary_group_id", "219a")
      assert accepts?("membership.secretary_group_id", "219")
      refute accepts?("membership.magazine.member_pricing", "sometimes")
      assert accepts?("membership.magazine.member_pricing", "tier")
      refute accepts?("membership.surcharge_percent", "2.3%")
      # Required settings can't be emptied; optional ones can. (Radiant only
      # saves a change, and a new setting starts blank.)
      assert accepts?("membership.name", "Example Growers")
      refute accepts?("membership.name", "")
      assert accepts?("membership.phone", "07 123 4567")
      assert accepts?("membership.phone", "")
    end

    test "a required on/off setting can be turned off and on" do
      key = "membership.features.subscription_on_details?"
      assert accepts?(key, "false")
      assert_equal false, Radiant::Config[key]
      assert accepts?(key, "true")
      assert_equal true, Radiant::Config[key]
      assert RadiantMembershipManager.organisation.feature?(:subscription_on_details), "the organisation reads it as on"
      Radiant::Config[key] = "false"
      refute RadiantMembershipManager.organisation.feature?(:subscription_on_details)
    end

    test "the organisation is read from the settings" do
      Radiant::Config["membership.name"] = "Example Growers"
      Radiant::Config["membership.placeholder_email_domain"] = "example.org"
      organisation = RadiantMembershipManager.organisation
      assert_equal "Example Growers", organisation.name
      assert organisation.placeholder_email?("12@example.org")
      assert_equal "NZD", organisation.currency
    end

    test "the payment provider is picked from those installed, or none" do
      providers = OnlinePayments.providers.dup
      OnlinePayments.register(:windcave, name: "Windcave") { :windcave_gateway }
      definition = Radiant::Config.definitions["membership.payment_provider"]
      assert_equal [["", ""], %w[Windcave windcave]], definition.selection
      assert_equal "Windcave", definition.selected("windcave")

      refute OnlinePayments.available?, "none chosen"
      Radiant::Config["membership.payment_provider"] = "windcave"
      assert_equal :windcave_gateway, OnlinePayments.gateway
      assert_raises(ActiveRecord::RecordInvalid) { Radiant::Config["membership.payment_provider"] = "paypal" }
      Radiant::Config["membership.payment_provider"] = ""
      assert_instance_of OnlinePayments::None, OnlinePayments.gateway
    ensure
      OnlinePayments.providers.replace(providers)
    end

    test "defaults are stored once, leaving a site's own values" do
      Settings::ConfigRow.where(key: Settings.defaults.keys).delete_all
      Settings::ConfigRow.create!(key: "membership.currency", value: "AUD")
      Settings::ConfigRow.create!(key: "membership.financial_year_end", value: "")
      stored = Settings.store_defaults
      refute_includes stored, "membership.currency"
      refute_includes stored, "membership.financial_year_end"
      assert_includes stored, "membership.member_id_label"
      assert_equal "AUD", Settings::ConfigRow.find_by(key: "membership.currency").value
      assert_equal "", Settings::ConfigRow.find_by(key: "membership.financial_year_end").value
      assert_equal "Member ID", Settings::ConfigRow.find_by(key: "membership.member_id_label").value
      assert_equal "false", Settings::ConfigRow.find_by(key: "membership.features.levels?").value
      assert_empty Settings.store_defaults
    end
  end
end
