# Applications to join, and whether someone registering ticked the
# newsletter box, kept until they confirm their email address (Dean, 26
# December 2026). Stores the new settings' defaults too.
class AddMembershipApplications < ActiveRecord::Migration[8.0]
  def up
    create_table :membership_applications do |t|
      t.integer :reader_id, null: false
      t.text :reason
      t.string :level                       # the level asked for, where there are several
      t.boolean :agreed_to_rules, null: false, default: false
      t.boolean :approved                   # nil until it's decided
      t.text :decline_reason
      t.datetime :decided_at
      t.integer :decided_by_id              # the administrator (a Radiant user)
      t.timestamps
    end unless table_exists?(:membership_applications)
    add_index :membership_applications, :reader_id unless index_exists?(:membership_applications, :reader_id)
    # nil except for someone who registered and hasn't confirmed yet.
    add_column :readers, :newsletter_on_confirming, :boolean unless column_exists?(:readers, :newsletter_on_confirming)
    RadiantMembershipManager::Settings.store_defaults
  end

  def down
    remove_column :readers, :newsletter_on_confirming
    drop_table :membership_applications
  end
end
