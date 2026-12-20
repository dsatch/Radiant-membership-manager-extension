require "rails/test_helper"

class EngineTest < ActiveSupport::TestCase
  test "loads as a Radiant extension, after the reader" do
    railties = Rails.application.railties.map(&:class)
    assert_includes railties, RadiantMembershipManager::Engine
    assert_includes Radiant::Extension.extensions, RadiantMembershipManager::Engine
    assert_equal "Membership manager", RadiantMembershipManager::Engine.extension_name
    assert_equal RadiantMembershipManager::VERSION, RadiantMembershipManager::Engine.version
  end

  test "keeps the old table names" do
    { Subscription: "subscriptions", Order: "orders", OrderLine: "order_lines", ProductRecord: "products",
      GroupSubscription: "group_subscriptions", XeroSync: "xero_syncs", XeroOrderSync: "xero_order_syncs",
      LevelRecord: "membership_levels", SubscriptionGroupRecord: "subscription_groups",
      MagazineTierRecord: "magazine_tiers", XeroConnection: "xero_connections" }.each do |model, table|
      assert_equal table, RadiantMembershipManager.const_get(model).table_name
      assert ActiveRecord::Base.connection.table_exists?(table), "#{table} is missing"
    end
  end

  test "the reader gains the membership columns and methods" do
    columns = RadiantReader::Reader.column_names
    %w[membership_id special_cases fax bank_account_number disallow_renewal_mails xero_id].each do |column|
      assert_includes columns, column
    end
    assert RadiantReader::Reader < RadiantMembershipManager::ReaderMembership
  end
end
