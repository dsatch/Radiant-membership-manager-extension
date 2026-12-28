module RadiantMembershipManager
  # A special case a reader has (SpecialCase), with what was filled in for
  # them and the last day it counts, if it ends.
  class ReaderSpecialCase < ActiveRecord::Base
    self.table_name = "reader_special_cases"

    belongs_to :reader, class_name: "RadiantReader::Reader"
    belongs_to :special_case, class_name: "RadiantMembershipManager::SpecialCase"

    belongs_to :payer, class_name: "RadiantReader::Reader", optional: true

    normalizes :detail, with: -> { _1.to_s.strip.presence }, apply_to_nil: true
    validates :detail, length: { maximum: 255 }

    def on?(date) = ends_on.nil? || date <= ends_on

    # Who pays for the reader because of it, if it's somebody else (Paying).
    def who_pays
      by = (special_case.payer || payer) if special_case.paid_by_another
      by unless by&.id == reader_id
    end

    # What's printed on the reader's invoices.
    def notes = [special_case.note, ("#{special_case.detail_label}: #{detail}" if special_case.print_detail && detail)].compact
  end
end
