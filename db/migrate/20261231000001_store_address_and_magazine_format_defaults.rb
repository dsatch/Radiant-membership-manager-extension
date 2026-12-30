# Whose postal address is needed, and whether the magazine is posted or
# electronic (Dean, 31 December 2026). An existing site goes on as it was:
# an address only where there's a magazine, which is posted.
class StoreAddressAndMagazineFormatDefaults < ActiveRecord::Migration[8.0]
  def up
    stored = RadiantMembershipManager::Settings.store_defaults
    FileUtils.touch(Radiant::Config.cache_file) if stored.any? && File.exist?(Radiant::Config.cache_file)
  end

  def down; end
end
