require "test_helper"

# A member's details as a list. Registering, updating them and the account
# page are tested as pages (test/rails/membership_pages_test.rb).
class MembershipPagesTest < Minitest::Test
  P = RadiantMembershipManager::MembershipPages
  SECRETARIES = 219
  NEWSLETTER = 211
  ORG = { "membership.name" => "Specialty Timbers NZ", "membership.short_name" => "STNZ",
          "membership.website" => "https://www.stnz.example", "membership.sender_email" => "noreply@stnz.example",
          "membership.secretary_group_id" => SECRETARIES.to_s, "membership.newsletter_group_id" => NEWSLETTER.to_s,
          "membership.after_signup_path" => "/join/registered", "membership.member_id_label" => "Membership ID" }.freeze

  def setup
    I18n.backend = I18n::Backend::Simple.new
    I18n.load_path = RadiantMembershipManager::LOCALE_FILES
    I18n.available_locales = [:en]
  end

  def organisation(settings = {}) = RadiantMembershipManager::Organisation.from_settings(ORG.merge(settings))

  def test_the_settings_check_the_after_signup_page
    errors = RadiantMembershipManager::Organisation.errors(ORG.merge("membership.after_signup_path" => "https://elsewhere.example/x"))
    assert_equal [["membership.after_signup_path", "must be a page on this site, starting with /, such as /join/registered"]], errors
    assert_empty RadiantMembershipManager::Organisation.errors(ORG.merge("membership.after_signup_path" => ""))
  end

  def test_the_details_page
    reader = { "membership_id" => 4321, "email" => "sam@example.nz", "post_line1" => "2 Rimu Street", "region" => "Bay of Plenty" }
    details = P.details(reader, organisation: organisation("membership.member_id_label" => "Member number"))
    assert_equal ["Member number", 4321, true], [details.member_id_label, details.member_id, details.subscription]
    # The old page's labels: each field titleized.
    assert_equal ["Email", "Phone", "Mobile", "Fax", "Organisation", "Notes", "Description", "Post Line1", "Post Line2", "Region",
                  "Postcode", "Post Organisation", "Post City", "Post Province", "Post Country"], details.rows.map(&:first)
    assert_equal ["sam@example.nz", nil, "2 Rimu Street", "Bay of Plenty"], details.rows.to_h.values_at("Email", "Phone", "Post Line1", "Region")
    refute P.details(reader, organisation: organisation("membership.features.subscription_on_details?" => "false")).subscription,
           "Specialty Timbers' page, without the subscription"
  end
end
