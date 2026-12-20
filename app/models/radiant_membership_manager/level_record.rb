module RadiantMembershipManager
  # A membership level or add-on, as admins will manage them (Levels has the
  # rules and checks). The pricing rules take it as a Level (to_rule).
  class LevelRecord < ActiveRecord::Base
    self.table_name = "membership_levels"

    scope :ordered, -> { order(:position, :id) }

    def to_rule
      Level.new(key:, name:, description:, annual_price:, current_account_code:, advance_account_code:,
                kind:, required:, waived_for_life_members:, position:, active:)
    end
  end
end
