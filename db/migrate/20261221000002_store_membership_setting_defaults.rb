# The membership settings' defaults, stored once where a site doesn't have
# them (see RadiantMembershipManager::Settings). An existing site's own
# values are left alone.
class StoreMembershipSettingDefaults < ActiveRecord::Migration[8.0]
  def up
    stored = RadiantMembershipManager::Settings.store_defaults
    say "stored membership setting defaults: #{stored.join(', ')}" if stored.any?
    FileUtils.touch(Radiant::Config.cache_file) if stored.any? && File.exist?(Radiant::Config.cache_file)
  end

  # The settings stay: a site may have changed them since.
  def down; end
end
