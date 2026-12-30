require "radiant_membership_manager/reports"

module RadiantMembershipManager
  # The members whose postal address the organisation needs and doesn't
  # have, with how to reach them (Dean, 31 December 2026). They can still
  # save their other details, and are asked for it when they renew.
  #
  # Who needs one is Organisation#address_from_everyone? and
  # #address_to_post_to?: everyone in the members group or a group below
  # it, or with an active subscription; or only those with an active
  # subscription that has the posted magazine.
  class MissingAddresses
    COLUMNS = %w[name email phone mobile post_line1 post_line2 post_city postcode].freeze

    # groups: the reader groups (Groups).
    def self.offered?(organisation) = organisation.address_from_everyone? || organisation.address_to_post_to?

    attr_reader :organisation, :groups

    def initialize(organisation:, groups:)
      @organisation = organisation
      @groups = groups
    end

    # members: every reader (Members::Member), in the order to list them.
    def rows(members, on:)
      listed = members.select { |m| missing?(m.reader) && needed?(m, on) }.map(&:reader)
      [[*Reports.id_columns(organisation), *COLUMNS],
       *listed.map { |r| [*Reports.ids(r, organisation), r.name, r.email, r.phone, r.mobile, r.post_line1, r.post_line2, r.post_city, r.postcode] }]
    end

    def csv(members, on:) = Reports.csv(rows(members, on:))
    def filename(on:) = Reports.filename(organisation.short_name, "members_without_an_address", on:)

    private

    def missing?(reader) = [reader.post_line1, reader.post_city, reader.postcode].any? { _1.to_s.strip.empty? }

    def needed?(member, on)
      active = member.subscriptions.select { _1.active?(on:) }
      return active.any?(&:magazine) unless organisation.address_from_everyone?

      active.any? || member.reader.group_ids.intersect?(member_group_ids)
    end

    def member_group_ids
      @member_group_ids ||= (id = organisation.members_group_id) ? [id, *groups.ids_below(id)] : []
    end
  end
end
