# Whether members have numbers of their own (membership.own_member_numbers?;
# Dean, 27 December 2026), and the last one given (MemberNumbers).
class AddOwnMemberNumbers < ActiveRecord::Migration[8.0]
  def up
    RadiantMembershipManager::Settings.store_defaults
    RadiantMembershipManager::MemberNumbers.with_last { nil }
    FileUtils.touch(Radiant::Config.cache_file) if File.exist?(Radiant::Config.cache_file)
  end

  def down; end
end
