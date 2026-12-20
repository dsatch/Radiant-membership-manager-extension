module RadiantMembershipManager
  # A magazine delivery tier, such as New Zealand or Rest of world, with its
  # price per copy and reader group. The rules take it as a MagazineTier
  # (to_rule).
  class MagazineTierRecord < ActiveRecord::Base
    self.table_name = "magazine_tiers"

    scope :ordered, -> { order(:position, :id) }

    def to_rule
      MagazineTier.new(key:, name:, price_per_copy:, current_account_code:, advance_account_code:,
                       group_id:, position:, active:, tax_free:)
    end
  end
end
