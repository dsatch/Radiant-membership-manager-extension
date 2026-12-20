require "rails/test_helper"
require RadiantMembershipManager::Engine.root.join("db/migrate/20261221000001_create_membership_tables").to_s

module RadiantMembershipManager
  # The migration on an existing site: NZFFA's old tables, as its schema and
  # the old migrations left them, with rows in them. Each test's changes are
  # rolled back (SQLite changes tables inside a transaction).
  class MigrationTest < ActiveSupport::TestCase
    def connection = ActiveRecord::Base.connection

    # NZFFA's tables before the port, with its own columns.
    def old_nzffa_tables
      %i[subscriptions orders order_lines products group_subscriptions xero_syncs xero_order_syncs
         membership_levels subscription_groups magazine_tiers xero_connections].each { |t| connection.drop_table(t) }
      connection.create_table(:subscriptions) do |t|
        t.string :membership_type
        t.integer :reader_id
        t.timestamps null: true
        t.string :ha_of_planted_trees
        t.string :term
        t.integer :main_branch_id
        t.boolean :belong_to_fft, default: false, null: false
        t.date :expires_on
        t.string :tree_grower_delivery_location
        t.boolean :receive_tree_grower_magazine
        t.date :begins_on
        t.date :cancelled_on
        t.integer :nz_tree_grower_copies, default: 1
        t.boolean :contribute_to_research_fund, default: false, null: false
        t.float :research_fund_contribution_amount
        t.boolean :research_fund_contribution_is_donation, default: false
      end
      connection.create_table(:orders) do |t|
        t.decimal :amount, precision: 10, scale: 2
        t.date :paid_on
        t.integer :subscription_id
        t.string :kind
        t.integer :old_subscription_id
        t.string :payment_method
        t.timestamps null: true
        t.text :details
        t.string :xero_id
        t.boolean :needs_xero_update, default: false
      end
      connection.create_table(:products) do |t|
        t.string :name
        t.integer :price
        t.string :xero_account
        t.timestamps null: true
      end
      %i[membership_id special_cases fax bank_account_number disallow_renewal_mails xero_id].each do |column|
        connection.remove_column(:readers, column)
      end
      connection.add_column(:readers, :nzffa_membership_id, :integer)
      connection.add_column(:readers, :special_cases, :string)
      connection.execute("INSERT INTO subscriptions (id, reader_id, ha_of_planted_trees, main_branch_id, begins_on, expires_on) " \
                         "VALUES (7, 3, '11 - 40', 42, '2025-01-01', '2025-12-31')")
      connection.execute("INSERT INTO orders (id, amount, paid_on, subscription_id, payment_method, xero_id) " \
                         "VALUES (9, 123.45, '2025-01-10', 7, 'Online', 'X-1')")
      connection.execute("INSERT INTO products (id, name, price, xero_account) VALUES (1, 'Book', 50, '4-3580')")
      [RadiantReader::Reader, Subscription, Order, ProductRecord].each(&:reset_column_information)
    end

    def migrate
      CreateMembershipTables.new.tap { |m| m.verbose = false }.migrate(:up)
      [RadiantReader::Reader, Subscription, Order, ProductRecord].each(&:reset_column_information)
    end

    teardown { [RadiantReader::Reader, Subscription, Order, ProductRecord].each(&:reset_column_information) }

    test "an existing site keeps its rows and old columns, and gains the generic columns" do
      old_nzffa_tables
      migrate

      row = connection.select_one("SELECT * FROM subscriptions WHERE id = 7")
      assert_equal "11 - 40", row["ha_of_planted_trees"]
      assert_equal 42, row["main_branch_id"]
      assert_nil row["level"]
      assert_equal 1, row["magazine_copies"]
      assert_equal 0, row["magazine_only"]
      %w[level add_ons main_group_id magazine_tier magazine_copies magazine_only contribution_amount
         contribution_is_donation].each { |column| assert connection.column_exists?(:subscriptions, column), column }

      order = connection.select_one("SELECT * FROM orders WHERE id = 9")
      assert_equal 123.45, order["amount"].to_f
      assert_equal "X-1", order["xero_id"]

      assert_equal :decimal, ProductRecord.columns_hash["price"].type
      assert_equal BigDecimal("50"), ProductRecord.find(1).price

      %w[membership_id special_cases fax bank_account_number disallow_renewal_mails xero_id
         nzffa_membership_id].each { |column| assert connection.column_exists?(:readers, column), column }
      %w[order_lines group_subscriptions xero_syncs xero_order_syncs membership_levels subscription_groups
         magazine_tiers xero_connections].each { |table| assert connection.table_exists?(table), table }
    end

    test "running it again changes nothing" do
      before = %i[subscriptions orders readers products].to_h { |t| [t, connection.columns(t).map { [_1.name, _1.sql_type] }] }
      migrate
      after = %i[subscriptions orders readers products].to_h { |t| [t, connection.columns(t).map { [_1.name, _1.sql_type] }] }
      assert_equal before, after
    end
  end
end
