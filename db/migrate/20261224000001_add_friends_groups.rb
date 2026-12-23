# Marks a reader group as the friends of the group above it, and stores the
# default of the setting that switches group friends on.
class AddFriendsGroups < ActiveRecord::Migration[7.0]
  def up
    add_column :groups, :friends, :boolean, default: false, null: false unless column_exists?(:groups, :friends)
    RadiantMembershipManager::Settings.store_defaults
  end

  def down = remove_column(:groups, :friends)
end
