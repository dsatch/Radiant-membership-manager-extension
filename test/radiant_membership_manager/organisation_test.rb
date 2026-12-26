require "test_helper"
require "i18n"

class OrganisationTest < Minitest::Test
  Organisation = RadiantMembershipManager::Organisation

  # An example organisation, not a real one.
  SETTINGS = {
    "membership.name" => "Example Growers Society",
    "membership.short_name" => "EGS",
    "membership.website" => "https://www.example.org",
    "membership.contact_email" => "admin@example.org",
    "membership.sender_email" => "noreply@example.org", "membership.secretary_group_id" => "219",
    "membership.back_office_emails" => "treasurer@example.org, secretary@example.org",
    "membership.postal_address" => "PO Box 1\n\nExampletown 1234\n",
    "membership.tax_label" => "GST#",
    "membership.tax_number" => "00-000-000",
    "membership.placeholder_email_domain" => "example.org",
    "membership.surcharge_percent" => "2.3", "membership.surcharge_account_code" => "6-2000",
    "membership.financial_year_end" => "03-31",
    "membership.features.main_group?" => "true", "membership.members_group_id" => "232"
  }.freeze

  def org(changes = {}) = Organisation.from_settings(SETTINGS.merge(changes))

  def test_every_setting_is_a_membership_setting_with_a_description
    keys = Organisation::SETTINGS.map(&:key)
    assert_equal keys.uniq, keys
    Organisation::SETTINGS.each do |s|
      assert s.key.start_with?("membership."), s.key
      refute_empty s.description.to_s, s.key
    end
  end

  def test_no_organisation_is_written_into_the_settings
    text = File.read(File.expand_path("../../lib/radiant_membership_manager/organisation.rb", __dir__)) +
           RadiantMembershipManager::LOCALE_FILES.map { |f| File.read(f) }.join
    %w[nzffa stnz farm\ forestry specialty\ timbers tree\ grower 10349 472\ 0432 13-843-503 gunn].each do |word|
      refute_match(/#{word}/i, text)
    end
  end

  def test_reads_the_settings
    o = org
    assert_equal "EGS", o.short_name
    assert_equal "EGS <noreply@example.org>", o.sender
    assert_equal "noreply@example.org", o.reply_to_email, "blank reply-to uses the sender"
    assert_equal %w[treasurer@example.org secretary@example.org], o.back_office_emails
    assert_equal ["PO Box 1", "Exampletown 1234"], o.postal_address_lines
    assert_equal "example.org", o.website_host
    assert_equal "NZD", o.currency, "the default"
    assert_equal "Member ID", o.member_id_label, "the default"
    assert_nil o.fax
  end

  def test_short_name_falls_back_to_the_name
    assert_equal "Example Growers Society", org("membership.short_name" => " ").short_name
  end

  def test_surcharge_and_financial_year
    o = org
    assert_equal BigDecimal("0.023"), o.surcharge_rate
    assert_equal RadiantMembershipManager::FinancialYear.new(end_month: 3, end_day: 31), o.financial_year
    assert_equal Date.new(2027, 3, 31), o.financial_year.end_on(Date.new(2026, 12, 13))
    surcharge = RadiantMembershipManager::Surcharge.new(rate: o.surcharge_rate, account_code: "200")
    assert_equal BigDecimal("0.023"), surcharge.rate
    assert_equal 0, org("membership.surcharge_percent" => "0").surcharge_rate
  end

  def test_the_surcharge_from_settings
    I18n.backend = I18n::Backend::Simple.new
    I18n.load_path = RadiantMembershipManager::LOCALE_FILES
    I18n.available_locales = [:en]
    surcharge = org.surcharge
    assert_equal [BigDecimal("0.023"), "6-2000", "Card surcharge"], [surcharge.rate, surcharge.account_code, surcharge.description]
    assert_nil org("membership.surcharge_percent" => "0", "membership.surcharge_account_code" => "").surcharge
    assert_equal "If you pay by card, a 2.3% surcharge is added to cover what card payments cost us.",
                 I18n.t("radiant_membership_manager.surcharge.notice", **org.interpolations)
    assert_equal %w[1.5 2 0.25], %w[1.5 2.0 0.25].map { org("membership.surcharge_percent" => _1).surcharge_percent }
  end

  def test_a_surcharge_needs_an_account
    errors = Organisation.errors(SETTINGS.merge("membership.surcharge_account_code" => " "))
    assert_equal [["membership.surcharge_account_code", "can't be blank when there's a card surcharge"]], errors
    assert_empty Organisation.errors(SETTINGS.merge("membership.surcharge_percent" => "0", "membership.surcharge_account_code" => ""))
    # A bad percentage is reported as itself, not as a missing account.
    assert_equal ["membership.surcharge_percent"],
                 Organisation.errors(SETTINGS.merge("membership.surcharge_percent" => "x", "membership.surcharge_account_code" => "")).map(&:first)
  end

  def test_features_are_off_unless_switched_on
    o = org
    assert o.feature?(:main_group)
    refute o.levels?, "one level unless switched on"
    refute o.magazine?
    refute o.feature?(:donations)
    assert_nil o.magazine_settings
    assert_raises(ArgumentError) { o.feature?(:forums) }
  end

  def test_placeholder_emails
    o = org
    assert o.placeholder_email?("1234@example.org")
    assert o.placeholder_email?("1234@EXAMPLE.ORG")
    refute o.placeholder_email?("jo@example.org")
    refute o.placeholder_email?("1234@example.org.nz")
    refute org("membership.placeholder_email_domain" => "").placeholder_email?("1234@example.org"), "no domain, every address is real"
    refute org("membership.placeholder_email_domain" => "a.b").placeholder_email?("1@axb"), "the dot is a dot"
  end

  def test_subscription_groups_settings
    assert_nil org("membership.members_group_id" => nil, "membership.features.main_group?" => "false").subscription_groups_settings,
               "none without a members group"
    assert_equal "can't be blank when members choose a main group",
                 Organisation.errors(SETTINGS.merge("membership.members_group_id" => nil)).to_h["membership.members_group_id"]
    o = org
    assert_equal({ members_group_id: 232, main_group: true, tracking_category: "Subscription group" }, o.subscription_groups_settings)
    assert_equal "main group", o.main_group_label
    off = org("membership.members_group_id" => "232", "membership.features.main_group?" => "false",
              "membership.subscription_groups.tracking_category" => "Region", "membership.main_group_label" => "main branch")
    assert_equal({ members_group_id: 232, main_group: false, tracking_category: "Region" }, off.subscription_groups_settings)
    assert_equal "main branch", off.main_group_label
    tree = RadiantMembershipManager::Groups.new([RadiantMembershipManager::Groups::Group.new(id: 232, name: "Members"), RadiantMembershipManager::Groups::Group.new(id: 21, name: "Waikato", ancestry: "232")])
    groups = RadiantMembershipManager::SubscriptionGroups.new([RadiantMembershipManager::SubscriptionGroup.new(group_id: 21, current_account_code: "1")], tree:, **off.subscription_groups_settings)
    assert_equal ["Region", false], [groups.tracking_category, groups.main_group]
  end

  def test_pricing_codes
    o = org("membership.special_cases" => "Life member = 107\nBranch life member = 101\nPaid branch life member = 111\nNo group levies = 120",
            "membership.pricing.life_member_codes" => "107 101", "membership.pricing.main_group_levy_waived_codes" => "111",
            "membership.pricing.group_levies_waived_codes" => "120", "membership.pricing.complimentary_magazine_codes" => "102")
    assert_equal({ life_member: true, main_group_levy_waived: false, group_levies_waived: false, complimentary_magazine: false }, o.pricing_for("204 101"))
    assert_equal({ life_member: false, main_group_levy_waived: true, group_levies_waived: true, complimentary_magazine: false }, o.pricing_for("111 120"))
    assert_equal({ life_member: false, main_group_levy_waived: false, group_levies_waived: false, complimentary_magazine: false }, o.pricing_for("1107"), "whole codes")
    assert o.pricing_for("102")[:complimentary_magazine]
    assert_equal({ life_member: false, main_group_levy_waived: false, group_levies_waived: false, complimentary_magazine: false }, org.pricing_for("107"), "no codes set")
    errors = Organisation.errors(SETTINGS.merge("membership.special_cases" => "Life member = 107",
                                                "membership.pricing.life_member_codes" => "107 101")).to_h
    assert_equal "has codes that aren't special cases: 101", errors["membership.pricing.life_member_codes"]
  end

  def test_magazine_settings
    o = org("membership.features.magazine?" => "true", "membership.magazine.name" => "Tree Grower",
            "membership.magazine.member_price" => "30", "membership.magazine.member_account_code" => "4-1500")
    settings = o.magazine_settings
    assert_equal({ name: "Tree Grower", member_pricing: :flat, member_price: "30", member_account_codes: { current: "4-1500" },
                   free_for_life_members: true, without_membership: false }, settings)
    magazine = RadiantMembershipManager::Magazine.new(**settings)
    assert_equal ["New Zealand", "Australia", "Rest of world"], magazine.tiers.map(&:name)
  end

  def test_a_flat_magazine_price_needs_a_price_and_account
    on = { "membership.features.magazine?" => "true" }
    errors = Organisation.errors(SETTINGS.merge(on)).to_h
    assert_match "flat price", errors["membership.magazine.member_price"]
    assert_match "flat price", errors["membership.magazine.member_account_code"]
    assert_empty Organisation.errors(SETTINGS.merge(on, "membership.magazine.member_pricing" => "tier"))
    assert_empty Organisation.errors(SETTINGS), "not needed with the magazine off"
    bad = Organisation.errors(SETTINGS.merge(on, "membership.magazine.member_pricing" => "sometimes", "membership.magazine.member_price" => "1.234")).to_h
    assert_match "flat, tier, optional", bad["membership.magazine.member_pricing"]
    assert_match "amount", bad["membership.magazine.member_price"]
  end

  def test_required_settings
    errors = Organisation.errors({}).to_h
    assert_equal "can't be blank", errors["membership.name"]
    assert_equal "can't be blank", errors["membership.website"]
    assert_equal "can't be blank", errors["membership.sender_email"]
    refute errors.key?("membership.secretary_group_id"), "not every organisation's groups have secretaries"
    refute errors.key?("membership.roles_group_id"), "other roles are optional"
    refute errors.key?("membership.currency"), "has a default"
    assert_equal 3, errors.size
  end

  def test_group_settings
    o = org("membership.roles_group_id" => "300", "membership.members_group_id" => "232",
            "membership.newsletter_group_id" => "211", "membership.non_members_group_id" => "255",
            "membership.past_members_group_id" => "237", "membership.non_renewed_members_group_id" => "238",
            "membership.resigned_group_id" => "239")
    assert_equal [219, 300, 232, 211, 255, 237, 238, 239],
                 [o.secretary_group_id, o.roles_group_id, o.members_group_id, o.newsletter_group_id, o.non_members_group_id,
                  o.past_members_group_id, o.non_renewed_members_group_id, o.resigned_group_id]
    assert_includes RadiantMembershipManager::Organisation.errors(SETTINGS.merge("membership.members_group_id" => "232",
                                                                                 "membership.non_members_group_id" => "232")),
                    ["membership.non_members_group_id", "can't be the members group"]
    assert_nil org("membership.members_group_id" => nil, "membership.features.main_group?" => "false").members_group_id,
               "the parent and status groups are optional"
    assert_nil org.past_members_group_id
    assert_nil org.resigned_group_id
  end

  def test_special_cases
    o = org("membership.special_cases" => "Life member = 107\n\n Complimentary magazine=102 \nDirect debit = 204")
    assert_equal({ "Life member" => "107", "Complimentary magazine" => "102", "Direct debit" => "204" }, o.special_cases)
    assert_empty org.special_cases
  end

  def test_marketplace_groups_come_from_the_marketplace_setting
    assert_empty org.marketplace_group_ids
    assert_equal [229, 12], org("marketplace.member_group_ids" => " 229, 12 ").marketplace_group_ids
  end

  def test_checks_each_kind_of_value
    bad = {
      "membership.website" => "example.org",
      "membership.sender_email" => "noreply",
      "membership.back_office_emails" => "a@example.org; b@example.org",
      "membership.currency" => "nzd",
      "membership.surcharge_percent" => "101",
      "membership.financial_year_end" => "02-30",
      "membership.features.magazine?" => "yes",
      "membership.logo_url" => "/images/logo.png",
      "membership.secretary_group_id" => "Secretary",
      "membership.roles_group_id" => "Treasurers",
      "membership.special_cases" => "Life member = 107\nDirect debit"
    }
    errors = Organisation.errors(SETTINGS.merge(bad)).to_h
    assert_equal bad.keys.sort, errors.keys.sort
    assert_match "month-day", errors["membership.financial_year_end"]
    error = assert_raises(Organisation::Invalid) { org(bad) }
    assert_equal 11, error.errors.size
    assert_empty Organisation.errors(SETTINGS.merge("membership.financial_year_end" => "6-30", "membership.surcharge_percent" => "100"))
  end

  def test_the_direct_credit_line_comes_from_the_settings
    assert_nil org.direct_credit_line, "no bank account: no line"
    nzffa = org("membership.bank_account" => "06 0501 0145507 00", "membership.member_id_label" => "Nzffa Membership")
    assert_equal "For Direct Crediting - Account No. 06 0501 0145507 00 - give your Nzffa Membership and name for reference:",
                 nzffa.direct_credit_line
    own = org("membership.bank_account" => "12 3456 7890123 00",
              "membership.direct_credit_note" => "Pay 100% by direct credit to %{account}, quoting your %{member_id_label}:")
    assert_equal "Pay 100% by direct credit to 12 3456 7890123 00, quoting your Member ID:", own.direct_credit_line

    errors = Organisation.errors(SETTINGS.merge("membership.direct_credit_note" => "Pay us by direct credit")).to_h
    assert_match "%{account}", errors["membership.direct_credit_note"]
    errors = Organisation.errors(SETTINGS.merge("membership.direct_credit_note" => "Pay %{account} by %{date}")).to_h
    assert_match "not %{date}", errors["membership.direct_credit_note"]
  end

  def test_member_facing_text_uses_the_settings
    I18n.backend = I18n::Backend::Simple.new
    I18n.load_path = RadiantMembershipManager::LOCALE_FILES
    I18n.available_locales = [:en]
    o = org
    assert_equal "Thanks for registering with EGS.", I18n.t("radiant_membership_manager.registration.thanks", **o.interpolations)
    assert_equal "EGS Renewals <noreply@example.org>", I18n.t("radiant_membership_manager.mail.renewals_from", **o.interpolations)
    assert_equal "Visit example.org/membership/details", I18n.t("radiant_membership_manager.mail.remittance_advice", **o.interpolations)
    assert_equal "GST# 00-000-000", I18n.t("radiant_membership_manager.receipt.tax_number", **o.interpolations)
    assert_equal "A member has just paid their subscription renewal on example.org.", I18n.t("radiant_membership_manager.back_office.member_renewed_online", **o.interpolations)
    assert_equal "A new member has just paid their registration on example.org.", I18n.t("radiant_membership_manager.back_office.new_member_paid_registration", **o.interpolations)
  end

  # Every %{...} in the text is a value the organisation provides.
  def test_text_only_uses_known_values
    known = org.interpolations.keys.map(&:to_s) +
            %w[url fund_name fund_name_in_sentence fund_name_lowercase amount date phone fax] + # given by DonationReceipt
            %w[name login signup] + # given by AccountTags
            %w[membership_id order_id address quantity] + # given by ProductsNotice
            %w[group count model] + # given by the member pages: a newsletter box's group, a form's errors
            %w[year magazine main_group levels account heading] + # given by the subscription pages
            %w[domain] + # given by the renewal batches page: the placeholder email domain
            %w[id today] + # given by the order pages
            %w[magazine] + # given by the reports page
            %w[organisation] + # given by the reader and group pages: the short name
            %w[callback link reason list names author email] + # given by the Xero page: its sign-in address, a link, what Xero said
            %w[until on reason phone email] + # given by the joining pages and emails, and the office's notice
            %w[by groups] + # given by the group friends pages: who registered a friend, the groups they were ticked for
            %w[kind members number path step] + # given by the setup wizard: a group's job, the members group, a step, a page's address
            %w[what now was other page pages one many things title word path_hint path slug names roles amount join log_in] # given by the guided setup's list: a part of it, a setting's new and present value
    RadiantMembershipManager::LOCALE_FILES.each do |file|
      File.read(file).scan(/%\{(\w+)\}/).flatten.each { |key| assert_includes known, key, file }
    end
  end
end
