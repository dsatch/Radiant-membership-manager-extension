require "rails/test_helper"
require_relative "../support/admin_pages"

module RadiantMembershipManager
  # The levels and add-ons table and the delivery tiers table in the
  # reader settings' "Membership administration" section.
  class AdminSetupTablesTest < ActionDispatch::IntegrationTest
    include AdminPages

    setup do
      admin_sign_in
      Radiant::Config["membership.features.levels?"] = "true"
      Radiant::Config["membership.features.magazine?"] = "true"
      Radiant::Config["membership.magazine.name"] = "Tree Grower"
      Radiant::Config["membership.magazine.member_pricing"] = "tier"
      @full = LevelRecord.create!(key: "full", name: "Full", annual_price: 61, current_account_code: "4-1010", position: 1)
      @levy = LevelRecord.create!(key: "admin", name: "Admin levy", annual_price: 10, current_account_code: "4-1020",
                                  kind: "add_on", required: true, position: 2)
      @nz = MagazineTierRecord.create!(key: "nz", name: "New Zealand", price_per_copy: 12.5, current_account_code: "4-2010", position: 1)
    end

    def level_params(record, **changes)
      record.attributes.slice(*SetupTables::LEVEL_FIELDS).merge(
        "required" => record.required ? "1" : nil, "waived_for_life_members" => record.waived_for_life_members ? "1" : nil,
        "active" => record.active ? "1" : nil
      ).merge(changes.transform_keys(&:to_s)).compact
    end

    def tier_params(record, **changes)
      record.attributes.slice(*SetupTables::TIER_FIELDS).merge(
        "active" => record.active ? "1" : nil, "tax_free" => record.tax_free ? "1" : nil
      ).merge(changes.transform_keys(&:to_s)).compact
    end

    def save(levels: nil, tiers: nil, config: {})
      put "/admin/reader_settings", params: { levels:, tiers:, config: }.compact
    end

    def reader
      RadiantReader::Reader.create!(forename: "Ann", surname: "Member", email: "ann@example.nz", password: "Rimu-2026",
                                    password_confirmation: "Rimu-2026", post_line1: "1 Tree Road", post_city: "Rotorua",
                                    postcode: "3010")
    end

    test "the edit page has a row per level and tier, keys fixed once saved, and blank rows to add more" do
      get "/admin/reader_settings/edit"
      assert_select "#membership_prices #membership_levels tbody tr", 4
      assert_select "input[name='levels[#{@full.id}][name]'][value='Full']"
      assert_select "input[name='levels[#{@full.id}][key]']", 0
      assert_select "input[name='levels[new_2][key]']"
      assert_select "select[name='levels[#{@levy.id}][kind]'] option[selected][value=add_on]"
      assert_select "#membership_magazine #magazine_tiers tbody tr", 2
      assert_select "input[name='tiers[#{@nz.id}][price_per_copy]'][value='12.5']"
      assert_select "input[name='tiers[new_1][key]']"
    end

    test "the settings page lists the levels and tiers" do
      @levy.update!(active: false)
      get "/admin/reader_settings"
      assert_select "#membership_settings p.level", 2
      assert_select "#membership_settings p.level", /Full\s*\$61\.00 4-1010/
      assert_select "#membership_settings p.level", /Admin levy.*\(Add-on\) - not offered/m
      assert_select "#membership_settings p.tier", /New Zealand\s*\$12\.50 4-2010/
    end

    test "the settings page saves as a browser sends it, blank rows and all" do
      Radiant::Config["membership.magazine.member_pricing"] = "tier"
      get "/admin/reader_settings/edit"
      assert_no_difference(-> { LevelRecord.count + MagazineTierRecord.count }) do
        submit_form("form[action$='/admin/reader_settings']", "levels[#{@full.id}][name]" => "Full member")
      end
      assert_response :redirect, -> { css_select(".error li").map(&:text).join("; ") }
      assert_equal "Full member", @full.reload.name
      # As the table was sent before, with the spare rows' price of 0.0.
      put "/admin/reader_settings", params: { levels: { @full.id => level_params(@full), "new_9" => { key: "", name: "", annual_price: "0.0", kind: "level", position: "0", active: "1" } } }
      assert_response :redirect
    end

    test "saving changes rows, adds new ones and ignores blank ones" do
      save(levels: { @full.id => level_params(@full, annual_price: "65.50", key: "changed"),
                     @levy.id => level_params(@levy, active: nil),
                     "new_2" => { key: "family", name: "Family", annual_price: "80", current_account_code: "4-1011",
                                  kind: "level", position: "3", active: "1" },
                     "new_3" => { key: "", name: "", kind: "level", position: "", active: "1" } },
           tiers: { @nz.id => tier_params(@nz, tax_free: "1"),
                    "new_1" => { key: "world", name: "Rest of world", price_per_copy: "20", current_account_code: "4-2011",
                                 position: "2", active: "1" } })
      assert_redirected_to "/admin/reader_settings"
      assert_equal [["full", 65.5, true], ["admin", 10, false], ["family", 80, true]],
                   LevelRecord.ordered.map { [_1.key, _1.annual_price.to_f, _1.active] }
      assert_equal %w[nz world], MagazineTierRecord.ordered.map(&:key)
      assert @nz.reload.tax_free
    end

    test "a refused row saves nothing, settings included, and the page shows the problem and the rows as entered" do
      save(levels: { @full.id => level_params(@full, annual_price: "-5"), @levy.id => level_params(@levy) },
           config: { "membership.name" => "Changed Name" })
      assert_response :unprocessable_entity
      assert_select "#membership_table_errors li", "full needs a price of 0 or more"
      assert_select "input[name='levels[#{@full.id}][annual_price]'][value='-5.0']"
      assert_equal 61, @full.reload.annual_price
      assert_not_equal "Changed Name", Radiant::Config["membership.name"]
    end

    test "a refused setting saves no rows" do
      save(levels: { @full.id => level_params(@full, name: "Full member"), @levy.id => level_params(@levy) },
           config: { "membership.website" => "example.org" })
      assert_response :unprocessable_entity
      assert_equal "Full", @full.reload.name
    end

    test "the rows are checked with the features as posted" do
      family = { key: "family", name: "Family", annual_price: "80", current_account_code: "4-1011", kind: "level", position: "3", active: "1" }
      save(levels: { @full.id => level_params(@full), @levy.id => level_params(@levy), "new_2" => family },
           config: { "membership.features.levels?" => "0" })
      assert_select "#membership_table_errors li", /only one level can be offered unless membership levels are switched on/
      save(levels: { @full.id => level_params(@full), @levy.id => level_params(@levy), "new_2" => family },
           config: { "membership.features.levels?" => "1" })
      assert_redirected_to "/admin/reader_settings"
    end

    test "a level, add-on or tier a subscription has can't be removed" do
      Subscription.create!(reader:, level: "full", add_ons: "admin2 admin extra_levy", magazine_tier: "nz")
      levy = LevelRecord.create!(key: "extra_levy", name: "Extra", annual_price: 0, current_account_code: "4-1030", kind: "add_on", position: 5)
      spare = LevelRecord.create!(key: "adm", name: "Spare", annual_price: 0, current_account_code: "4-1030", kind: "add_on", position: 4)
      save(levels: { @full.id => level_params(@full), @levy.id => level_params(@levy, remove: "1"),
                     spare.id => level_params(spare, remove: "1"), levy.id => level_params(levy, remove: "1") },
           tiers: { @nz.id => tier_params(@nz, remove: "1") })
      assert_response :unprocessable_entity
      assert_select "#membership_table_errors li", "admin is used by 1 subscription; untick Offered instead"
      assert_select "#membership_table_errors li", "extra_levy is used by 1 subscription; untick Offered instead"
      assert_select "#membership_table_errors li", "nz is used by 1 subscription; untick Offered instead"
      assert_select "#membership_table_errors li", { text: /\Aadm /, count: 0 }

      save(levels: { @full.id => level_params(@full), @levy.id => level_params(@levy), spare.id => level_params(spare, remove: "1") })
      assert_redirected_to "/admin/reader_settings"
      assert_not LevelRecord.exists?(spare.id)
    end

    test "without the magazine, tiers are checked only for their keys and names" do
      Radiant::Config["membership.features.magazine?"] = "false"
      save(tiers: { @nz.id => tier_params(@nz, name: "") })
      assert_response :unprocessable_entity
      assert_select "#membership_table_errors li", "nz needs a name"
      save(tiers: { @nz.id => tier_params(@nz, price_per_copy: "", current_account_code: "", active: nil) })
      assert_redirected_to "/admin/reader_settings"
      assert_nil @nz.reload.price_per_copy
    end
  end
end
