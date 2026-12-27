# What the subscription pages need stored, added where missing:
#
# - Each order line keeps what it was priced from: its key (which level,
#   add-on, group or product), quantity, unit price, account codes and
#   tracking. An upgrade credits back the refundable lines of the order it
#   replaces, and the invoice in the accounts is built from them. The old lines had
#   only a kind, particular and amount; a site's cutover import fills the
#   new columns for the orders it keeps.
# - A magazine tier can be free of tax (NZFFA's overseas deliveries), so
#   its subscriptions' printed total isn't called tax-inclusive.
class AddOrderLineDetails < ActiveRecord::Migration[7.0]
  def up
    {
      key: [:string],
      quantity: [:integer],
      unit_amount: [:decimal, { precision: 10, scale: 2 }],
      current_account_code: [:string],
      advance_account_code: [:string],
      tracking: [:text]
    }.each do |column, (type, options)|
      add_column :order_lines, column, type, **(options || {}) unless column_exists?(:order_lines, column)
    end
    add_column :magazine_tiers, :tax_free, :boolean, null: false, default: false unless column_exists?(:magazine_tiers, :tax_free)
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
