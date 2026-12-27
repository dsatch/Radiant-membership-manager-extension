module RadiantMembershipManager
  # A member's details as a list, for a page that shows them beside a form,
  # as the conference's registration does. It was the member's details page,
  # ported with registering and updating from Specialty Timbers'
  # MembershipController; those are the reader extension's pages now, which
  # the membership manager adds to (MemberAccounts; Dean, 26 December 2026).
  #
  # The member number is labelled by the membership.member_id_label
  # setting, where Specialty Timbers' said "Membership ID" and NZFFA's
  # "Nzffa Membership".
  module MembershipPages
    # The fields listed, after the member number, in order. Not the reader's
    # notes, which are the office's own (Dean, 26 December 2026).
    DETAIL_FIELDS = %w[email phone mobile fax organisation description post_line1 post_line2 region postcode
                       post_organisation post_city post_province post_country].freeze

    Details = Data.define(:member_id_label, :member_id, :rows, :subscription)

    # reader: its fields by name, as strings. member_id: its member number.
    def self.details(reader, member_id:, organisation:)
      rows = DETAIL_FIELDS.map { |field| [field.split("_").map(&:capitalize).join(" "), reader[field]] }
      Details.new(member_id_label: organisation.member_id_label, member_id:, rows:,
                  subscription: organisation.feature?(:subscription_on_details))
    end
  end
end
