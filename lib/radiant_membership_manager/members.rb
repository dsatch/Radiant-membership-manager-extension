require "date"
require "radiant_membership_manager/groups"
require "radiant_membership_manager/reports"

module RadiantMembershipManager
  # The members report: a CSV of every reader, with their contact details,
  # membership status, branches and action groups, roles, special cases,
  # newsletters, and the other details the office keeps. Ported from NZFFA's Admin::ReportsController#members (bf0b6f3)
  # and the ReaderMixin methods behind its columns.
  class Members
    # What the report needs from a reader's active subscription: the main
    # branch's group id, and the subscription's group ids.
    ActiveSubscription = Data.define(:main_branch_group_id, :group_ids) do
      def initialize(main_branch_group_id: nil, group_ids: []) = super
    end

    # A reader (a Reports::Subscriber), their active subscription (nil if
    # none), and all their subscriptions (Reports::Subscription), for their
    # membership status.
    Member = Data.define(:reader, :active_subscription, :subscriptions) do
      def initialize(reader:, active_subscription: nil, subscriptions: []) = super
    end

    BRANCH_COLUMNS = %w[main_branch_group_id associated_branch_group_ids_string action_group_group_ids_string].freeze
    STATUSES = ["member", "non-renewed member", "past member"].freeze

    attr_reader :organisation, :branches, :magazine_group_ids, :groups

    # branches: the organisation's branches and action groups (Branch), in
    # their groups' order. magazine_group_ids: the magazine tiers' groups.
    # groups: the reader groups (Groups), for the member roles and
    # newsletters below their parent groups.
    def initialize(organisation:, branches: [], magazine_group_ids: [], groups: Groups.new)
      @organisation = organisation
      @branches = branches.to_a
      @magazine_group_ids = magazine_group_ids.to_a.freeze
      @groups = groups
    end

    # The columns: NZFFA's, with the member number's heading as in the
    # other reports and the Tree Grower groups as the magazine's; the
    # branch columns only when branches are switched on, and the
    # magazine's only when the magazine is. Added, as Dean decided: the
    # membership status, a yes/no column for each special case and each
    # newsletter.
    def columns
      [*%w[id membership_id forename surname email phone mobile fax post_line1 post_line2 post_city post_province
           post_country postcode],
       *(BRANCH_COLUMNS if organisation.branches?),
       "status", "special_cases", *special_case_columns.keys, "identifiers", "bank_account_number",
       *("magazine_group_ids" if organisation.magazine?),
       *newsletter_columns.keys,
       "disallow_renewal_mails"]
    end

    # The readers given who have a membership status, in the order given
    # (the old report's was every reader, by name, as the reader extension
    # orders readers). Others, such as resigned members and readers who
    # were never members, are left out, as Dean decided.
    def rows(members, on: Date.today)
      [columns, *members.filter_map { |m| (status = status(m, on:)) && row(m, status) }]
    end

    def csv(members, on: Date.today) = Reports.csv(rows(members, on:))

    # The download's file name, such as nzffa_members_2026-12-14.csv. (The
    # old one was separated by tabs, though named .csv, had the time too,
    # with colons, and closed its quotes before ".csv".)
    def filename(on:) = Reports.filename(organisation.short_name, "members", on:)

    # A member's status: "member" with an active subscription. Otherwise,
    # for a reader still in the past members or non-renewed members group,
    # or still in a member-only group (their subscription has expired but
    # the "Re-apply subscription groups" button hasn't yet moved them), it's
    # worked out from their subscriptions by the button's rules, so it's
    # always current: "non-renewed member" if a subscription expired last
    # calendar year (any subscription, as the button took them; its query
    # left out one expiring on 1 January), otherwise "past member" if they
    # ever had a paid subscription. Anyone else has none: when a member
    # resigns, staff take them out of those groups.
    def status(member, on:)
      return "member" if member.active_subscription
      return unless member.reader.group_ids.intersect?(status_group_ids)
      year = on.year - 1
      if member.subscriptions.any? { |s| s.expires_on > Date.new(year, 1, 1) && s.expires_on <= Date.new(year, 12, 31) }
        return "non-renewed member"
      end
      "past member" if member.subscriptions.any?(&:paid?)
    end

    # The groups that keep a former member's status: the past members and
    # non-renewed members groups, and every member-only group.
    def status_group_ids
      @status_group_ids ||= [organisation.past_members_group_id, organisation.non_renewed_members_group_id,
                             *groups.ids_below(organisation.subscriptions_group_id)].compact
    end

    # The member roles' groups: the secretaries' and every group below the
    # member roles group.
    def role_group_ids = [organisation.secretary_group_id, *groups.ids_below(organisation.roles_group_id)].uniq

    private

    # heading => code, from the special cases setting.
    def special_case_columns = organisation.special_cases.to_h { |name, code| [Reports.slug(name), code] }

    # heading => group id, for each newsletter group, in tree order.
    def newsletter_columns = groups.below(organisation.newsletters_group_id).to_h { |g| [Reports.slug(g.name), g.id] }

    def row(member, status)
      r = member.reader
      cases = r.special_cases.to_s.split(" ")
      [r.id, r.membership_id, r.forename, r.surname, r.email, r.phone, r.mobile, r.fax, r.post_line1, r.post_line2,
       r.post_city, r.post_province, r.post_country, r.postcode,
       *(branch_values(member) if organisation.branches?),
       status, r.special_cases, *special_case_columns.values.map { |code| cases.include?(code).to_s },
       ids_in(r.group_ids, role_group_ids), r.bank_account_number,
       *(ids_in(r.group_ids, magazine_group_ids) if organisation.magazine?),
       *newsletter_columns.values.map { |id| r.group_ids.include?(id).to_s },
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
