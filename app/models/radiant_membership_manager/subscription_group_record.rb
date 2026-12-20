module RadiantMembershipManager
  # A subscription group's levy and Xero accounts: one row for each reader
  # group below the members group that a subscription can include. The old
  # code kept these on the groups table (annual_levy and a comma-separated
  # account_codes); they have their own table now (Dean, 21 Dec 2026). The
  # rules take it as a SubscriptionGroup (to_rule).
  class SubscriptionGroupRecord < ActiveRecord::Base
    self.table_name = "subscription_groups"

    belongs_to :group, class_name: "RadiantReader::Group"
    validates :group_id, uniqueness: true

    def to_rule
      SubscriptionGroup.new(group_id:, annual_levy:, current_account_code:, advance_account_code:,
                            admin_current_account_code:, admin_advance_account_code:, active:)
    end
  end
end
