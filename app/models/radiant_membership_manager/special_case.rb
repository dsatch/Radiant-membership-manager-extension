module RadiantMembershipManager
  # A special case a reader can have, such as Life member: what's free for
  # them, a note on their invoices, and something staff fill in for each,
  # such as an order number. Administrators add them with a wizard
  # (SpecialCaseWizard) and tick them on readers (SpecialCaseTicks).
  class SpecialCase < ActiveRecord::Base
    self.table_name = "membership_special_cases"

    # What a case can make free: the charges in the base subscription (the
    # levels and add-ons marked for it), the main group's levy (every
    # group's, without main groups), and the magazine.
    FREE = %w[free_subscription free_levies free_magazine].freeze

    has_many :reader_special_cases, class_name: "RadiantMembershipManager::ReaderSpecialCase", foreign_key: :special_case_id
    has_many :readers, through: :reader_special_cases, class_name: "RadiantReader::Reader"

    # Who pays for everyone who has it, if it's the same reader for all of
    # them (Paying). Otherwise paid_by_another has one chosen for each.
    belongs_to :payer, class_name: "RadiantReader::Reader", optional: true

    normalizes :name, :description, :note, :detail_label, :code, with: -> { _1.to_s.gsub("\r\n", "\n").strip.presence }, apply_to_nil: true

    validates :name, presence: true, uniqueness: { case_sensitive: false }, length: { maximum: 100 }
    validates :code, uniqueness: true, format: { without: /\s/ }, length: { maximum: 50 }, allow_nil: true
    validates :description, :detail_label, length: { maximum: 255 }

    after_save :take_old_codes, if: :saved_change_to_code?
    before_destroy { throw :abort if reader_special_cases.exists? }

    scope :ordered, -> { order(:name, :id) }
    scope :offered, -> { where(active: true) }

    # The charges the base subscription covers, whichever case it's free for.
    def self.base_charges = LevelRecord.ordered.where(active: true, waived_for_life_members: true)

    # What a reader's cases on the day make free, for PriceCalculator#quote.
    # The levies go to the rule for organisations with main groups and the
    # one for those without; each ignores the other's.
    def self.pricing(cases, magazine_only: false)
      levies = cases.any?(&:free_levies)
      { base_subscription_free: cases.any?(&:free_subscription), main_group_levy_waived: levies, group_levies_waived: levies,
        complimentary_magazine: cases.any? { _1.free_magazine_for?(magazine_only:) } }
    end

    # A case that makes the subscription free has the magazine free with it,
    # not on its own, as for life members before.
    def free_magazine_for?(magazine_only:) = free_magazine && !(magazine_only && free_subscription)

    def free = FREE.select { self[_1] }

    private

    # Everyone its code was typed on before has it now.
    def take_old_codes
      return if code.blank?

      have = reader_special_cases.pluck(:reader_id)
      (OldSpecialCases.readers(code) - have).each { reader_special_cases.create!(reader_id: _1) }
    end
  end
end
