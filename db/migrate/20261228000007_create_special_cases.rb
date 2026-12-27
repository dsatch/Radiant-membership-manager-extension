# Special cases as records, such as life members (SpecialCase), in place of
# codes typed on each reader and the settings that said what they meant
# (Dean, 28 December 2026). The old codes stay on the readers as a record.
class CreateSpecialCases < ActiveRecord::Migration[8.0]
  def up
    create_table :membership_special_cases do |t|
      t.string :name, null: false
      t.string :description                                  # for staff
      t.boolean :free_subscription, null: false, default: false
      t.boolean :free_levies, null: false, default: false
      t.boolean :free_magazine, null: false, default: false
      t.text :note                                           # printed on the invoice
      t.string :detail_label                                 # what staff fill in for each reader
      t.boolean :print_detail, null: false, default: false
      t.string :code                                         # what was typed on readers before
      t.boolean :active, null: false, default: true          # still offered
      t.timestamps
      t.index :code, unique: true
    end unless table_exists?(:membership_special_cases)

    create_table :reader_special_cases do |t|
      t.integer :reader_id, null: false
      t.integer :special_case_id, null: false
      t.string :detail
      t.date :ends_on                                        # the last day it counts
      t.timestamps
      t.index %i[reader_id special_case_id], unique: true
      t.index :special_case_id
    end unless table_exists?(:reader_special_cases)

    made = RadiantMembershipManager::OldSpecialCases.move_settings!
    say "special cases made from the settings: #{made.map(&:name).join(', ')}" if made.any?
    FileUtils.touch(Radiant::Config.cache_file) if File.exist?(Radiant::Config.cache_file)
  end

  # They hold members' records: they stay.
  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
