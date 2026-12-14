require "radiant_membership_manager/reports"

module RadiantMembershipManager
  # The members report: a CSV of every reader, with their contact details,
  # branches and action groups, roles, and the other details the office
  # keeps. Ported from NZFFA's Admin::ReportsController#members (bf0b6f3)
  # and the ReaderMixin methods behind its columns.
  class Members
    # What the report needs from a reader's active subscription: the main
    # branch's group id, and the subscription's group ids.
    ActiveSubscription = Data.define(:main_branch_group_id, :group_ids) do
      def initialize(main_branch_group_id: nil, group_ids: []) = super
    end

    # A reader (a Reports::Subscriber) and their active subscription, or
    # nil if they have none.
    Member = Data.define(:reader, :active_subscription) do
      def initialize(reader:, active_subscription: nil) = super
    end

    BRANCH_COLUMNS = %w[main_branch_group_id associated_branch_group_ids_string action_group_group_ids_string].freeze

    attr_reader :organisation, :branches, :magazine_group_ids

    # branches: the organisation's branches and action groups (Branch), in
    # their groups' order. magazine_group_ids: the magazine tiers' groups.
    def initialize(organisation:, branches: [], magazine_group_ids: [])
      @organisation = organisation
      @branches = branches.to_a
      @magazine_group_ids = magazine_group_ids.to_a.freeze
    end

    # NZFFA's columns, with the member number's heading as in the other
    # reports and the Tree Grower groups as the magazine's. The branch
    # columns appear only when branches are switched on, and the
    # magazine's only when the magazine is.
    def columns
      [*%w[id membership_id forename surname email phone mobile fax post_line1 post_line2 post_city post_province
           post_country postcode],
       *(BRANCH_COLUMNS if organisation.branches?),
       "special_cases", "identifiers", "bank_account_number",
       *("magazine_group_ids" if organisation.magazine?),
       "disallow_renewal_mails"]
    end

    # As before: every reader given, in the order given (the old report's
    # was by name, as the reader extension orders readers).
    def rows(members) = [columns, *members.map { |m| row(m) }]

    def csv(members) = Reports.csv(rows(members))

    # The download's file name, such as nzffa_members_2026-12-14.csv. (The
    # old one was separated by tabs, though named .csv, had the time too,
    # with colons, and closed its quotes before ".csv".)
    def filename(on:) = Reports.filename(organisation.short_name, "members", on:)

    private

    def row(member)
      r = member.reader
      [r.id, r.membership_id, r.forename, r.surname, r.email, r.phone, r.mobile, r.fax, r.post_line1, r.post_line2,
       r.post_city, r.post_province, r.post_country, r.postcode,
       *(branch_values(member) if organisation.branches?),
       r.special_cases, ids_in(r.group_ids, organisation.role_group_ids), r.bank_account_number,
       *(ids_in(r.group_ids, magazine_group_ids) if organisation.magazine?),
       r.disallow_renewal_mails]
    end

    # As before, blank without an active subscription. With one: the main
    # branch's group; the marketplace's groups the subscription includes
    # (the old FFT marketplace group), then its branches' groups; and the
    # marketplace's groups again, then the action groups the reader (not
    # the subscription) is in. Branch and action groups are in the order
    # the branches are given (the old report's was the groups' position).
    def branch_values(member)
      sub = member.active_subscription
      return [nil, nil, nil] unless sub
      marketplace = organisation.marketplace_group_ids.select { |id| sub.group_ids.include?(id) }
      branch_ids = group_ids_of(:branch?).select { |id| sub.group_ids.include?(id) }
      action_ids = group_ids_of(:action_group?).select { |id| member.reader.group_ids.include?(id) }
      [sub.main_branch_group_id, (marketplace + branch_ids).join(" "), (marketplace + action_ids).join(" ")]
    end

    def group_ids_of(kind) = branches.select(&kind).filter_map(&:group_id)

    # The reader's groups among these, in the reader's order, separated by
    # spaces, as before.
    def ids_in(group_ids, ids) = (group_ids & ids).join(" ")
  end
end
