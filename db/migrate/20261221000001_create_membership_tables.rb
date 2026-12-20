# The membership manager's tables, the same for every organisation, as
# decided on 21 December 2026:
#
# - The old tables keep their names (subscriptions, orders, order_lines,
#   products, group_subscriptions, xero_syncs, xero_order_syncs), and their
#   columns keep the old names, types and defaults. Each is created only if
#   it's missing, so on an existing site the rows stay where they are.
# - Columns the generic rules need are added where missing. An existing
#   site's own columns (such as NZFFA's ha_of_planted_trees or Specialty
#   Timbers' business_size) are left alone: the site's cutover import fills
#   the generic columns from them, then removes them.
# - New tables hold what was in settings or code: membership levels and
#   add-ons, subscription groups' levies and Xero accounts (which were
#   columns on the reader's groups table), magazine tiers, and the Xero
#   connection's tokens (which were in config/application.yml).
# - Prices and levies are dollars and cents. Products' price was whole
#   dollars; it becomes a decimal, keeping its values (50 is 50.00).
# - The reader gains the old membership columns, the member number as
#   membership_id (NZFFA's sites called it nzffa_membership_id; their
#   import copies it across, then removes the old column).
class CreateMembershipTables < ActiveRecord::Migration[8.0]
  def up
    create_table :subscriptions do |t|
      t.integer :reader_id
      t.date :begins_on
      t.date :expires_on
      t.date :cancelled_on
      t.timestamps null: true
    end unless table_exists?(:subscriptions)
    add_missing :subscriptions,
                level: [:string],                                     # a level's key; blank for the one level
                add_ons: [:string],                                   # the optional add-ons' keys, separated by spaces
                main_group_id: [:integer],
                magazine_tier: [:string],
                magazine_copies: [:integer, { default: 1, null: false }],
                magazine_only: [:boolean, { default: false, null: false }],
                contribution_amount: [:decimal, { precision: 10, scale: 2 }],
                contribution_is_donation: [:boolean, { default: false, null: false }]
    add_index :subscriptions, :reader_id unless index_exists?(:subscriptions, :reader_id)

    create_table :orders do |t|
      t.decimal :amount, precision: 10, scale: 2
      t.date :paid_on
      t.integer :subscription_id
      t.string :kind
      t.integer :old_subscription_id
      t.string :payment_method
      t.text :details
      t.timestamps null: true
    end unless table_exists?(:orders)
    add_missing :orders,
                xero_id: [:string],
                needs_xero_update: [:boolean, { default: false }]
    add_index :orders, :subscription_id unless index_exists?(:orders, :subscription_id)
    add_index :orders, :xero_id unless index_exists?(:orders, :xero_id)

    create_table :order_lines do |t|
      t.integer :order_id
      t.string :kind
      t.string :particular
      t.decimal :amount, precision: 8, scale: 2
      t.boolean :is_refundable, default: true
      t.timestamps null: true
    end unless table_exists?(:order_lines)
    add_index :order_lines, :order_id unless index_exists?(:order_lines, :order_id)

    create_table :products do |t|
      t.string :name
      t.decimal :price, precision: 10, scale: 2
      t.string :xero_account
      t.timestamps null: true
    end unless table_exists?(:products)
    change_column :products, :price, :decimal, precision: 10, scale: 2 if column_exists?(:products, :price, :integer)

    create_table :group_subscriptions do |t|
      t.integer :group_id
      t.integer :subscription_id
      t.timestamps null: true
    end unless table_exists?(:group_subscriptions)
    add_index :group_subscriptions, :subscription_id unless index_exists?(:group_subscriptions, :subscription_id)

    create_table :xero_syncs do |t|
      t.datetime :completed_at
      t.integer :xero_order_syncs_count
      t.timestamps null: true
    end unless table_exists?(:xero_syncs)

    create_table :xero_order_syncs do |t|
      t.integer :xero_sync_id
      t.integer :order_id
      t.string :xero_invoice_id
      t.string :xero_payment_id
      t.text :description
      t.timestamps null: true
    end unless table_exists?(:xero_order_syncs)

    create_table :membership_levels do |t|
      t.string :key, null: false
      t.string :name, null: false
      t.text :description
      t.decimal :annual_price, precision: 10, scale: 2, null: false, default: 0
      t.string :current_account_code
      t.string :advance_account_code
      t.string :kind, null: false, default: "level" # level or add_on
      t.boolean :required, null: false, default: false
      t.boolean :waived_for_life_members, null: false, default: false
      t.integer :position, null: false, default: 0
      t.boolean :active, null: false, default: true # still offered
      t.timestamps
      t.index :key, unique: true
    end unless table_exists?(:membership_levels)

    create_table :subscription_groups do |t|
      t.integer :group_id, null: false
      t.decimal :annual_levy, precision: 10, scale: 2, null: false, default: 0
      t.string :current_account_code
      t.string :advance_account_code
      t.string :admin_current_account_code
      t.string :admin_advance_account_code
      t.boolean :active, null: false, default: true
      t.timestamps
      t.index :group_id, unique: true
    end unless table_exists?(:subscription_groups)

    create_table :magazine_tiers do |t|
      t.string :key, null: false
      t.string :name, null: false
      t.decimal :price_per_copy, precision: 10, scale: 2
      t.string :current_account_code
      t.string :advance_account_code
      t.integer :group_id
      t.integer :position, null: false, default: 0
      t.boolean :active, null: false, default: true
      t.timestamps
      t.index :key, unique: true
    end unless table_exists?(:magazine_tiers)

    # One row: the connection to the organisation's Xero, its tokens
    # encrypted (Active Record encryption, keys in Rails credentials).
    create_table :xero_connections do |t|
      t.string :tenant_id
      t.text :access_token
      t.text :refresh_token
      t.integer :expires_at # seconds since 1970, as Xero gives it
      t.timestamps
    end unless table_exists?(:xero_connections)

    add_missing :readers,
                membership_id: [:integer],
                special_cases: [:string],
                fax: [:string],
                bank_account_number: [:string],
                disallow_renewal_mails: [:boolean, { default: false }],
                xero_id: [:string]
    add_index :readers, :membership_id unless index_exists?(:readers, :membership_id)
  end

  # The tables and columns hold members' records: they stay.
  def down
    raise ActiveRecord::IrreversibleMigration
  end

  private

  def add_missing(table, columns)
    columns.each do |name, (type, options)|
      add_column table, name, type, **(options || {}) unless column_exists?(table, name)
    end
  end
end
