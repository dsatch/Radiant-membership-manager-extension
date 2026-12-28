# Somebody else who pays for a member's subscription (Paying; Dean, 28
# December 2026): chosen for a special case or for each reader who has it,
# and kept on each invoice when it's made.
class AddPayers < ActiveRecord::Migration[8.0]
  def change
    add_column :membership_special_cases, :paid_by_another, :boolean, null: false, default: false, if_not_exists: true
    add_column :membership_special_cases, :payer_id, :integer, if_not_exists: true
    add_column :reader_special_cases, :payer_id, :integer, if_not_exists: true
    add_column :orders, :payer_id, :integer, if_not_exists: true
    add_index :reader_special_cases, :payer_id, if_not_exists: true
    add_index :orders, :payer_id, if_not_exists: true
  end
end
