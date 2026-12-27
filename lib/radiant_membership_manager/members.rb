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
    # group's id, and the subscription's group ids.
    ActiveSubscription = Data.define(:main_group_id, :group_ids) do
      def initialize(main_group_id: nil, group_ids: []) = super
    end

    # A reader (a Reports::Subscriber), their active subscription (nil if
    # none), and all their subscriptions (Reports::Subscription), for their
    # membership status.
    Member = Data.define(:reader, :active_subscription, :subscriptions) do
      def initialize(reader:, active_subscription: nil, subscriptions: []) = super
    end

    STATUSES = ["member", "non-renewed member", "past member"].freeze

    attr_reader :organisation, :magazine_group_ids, :groups, :special_cases

    # magazine_group_ids: the magazine tiers' groups. groups: the reader
    # groups (Groups), for the subscription groups and member roles below
    # their parent groups. special_cases: the organisation's, as name => id.
    def initialize(organisation:, magazine_group_ids: [], groups: Groups.new, special_cases: {})
      @organisation = organisation
      @magazine_group_ids = magazine_group_ids.to_a.freeze
      @groups = groups
      @special_cases = special_cases
    end

    # The columns: NZFFA's, with the member number's heading as in the
    # other reports and the Tree Grower groups as the magazine's, and the
    # magazine's only when the magazine is on. NZFFA's three branch columns
    # become, as Dean decided, the main group's (when the organisation has
    # main groups) and one for each heading of subscription groups, such as
    # branches_group_ids. Added, as Dean decided: the membership status, a
    # yes/no column for each special case and each newsletter.
    def columns
      [*Reports.id_columns(organisation),
       *%w[forename surname email phone mobile fax post_line1 post_line2 post_city post_province
           post_country postcode],
       *subscription_group_columns.keys,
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
    # or still in the members group or one below it (their subscription has expired but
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
    # non-renewed members groups, the members group and every group below it.
    def status_group_ids
      @status_group_ids ||= [organisation.past_members_group_id, organisation.non_renewed_members_group_id,
                             organisation.members_group_id, *groups.ids_below(organisation.members_group_id)].compact
    end

    # The member roles' groups: the secretaries' and every group below the
    # member roles group.
    def role_group_ids = [organisation.secretary_group_id, *groups.ids_below(organisation.roles_group_id)].compact.uniq

    private

    # heading => special case id.
    def special_case_columns = special_cases.to_h { |name, id| [Reports.slug(name), id] }

    # The newsletter column, when the newsletter group is set: whether
    # the reader has opted in.
    def newsletter_columns = organisation.newsletter_group_id ? { "newsletter" => organisation.newsletter_group_id } : {}

    def row(member, status)
      r = member.reader
      [*Reports.ids(r, organisation), r.forename, r.surname, r.email, r.phone, r.mobile, r.fax, r.post_line1, r.post_line2,
       r.post_city, r.post_province, r.post_country, r.postcode,
       *subscription_group_values(member),
       status, r.special_cases, *special_case_columns.values.map { |id| r.special_case_ids.include?(id).to_s },
       ids_in(r.group_ids, role_group_ids), r.bank_account_number,
       *(ids_in(r.group_ids, magazine_group_ids) if organisation.magazine?),
       *newsletter_columns.values.map { |id| r.group_ids.include?(id).to_s },
       r.disallow_renewal_mails]
    end

    # heading => group ids, for the main group (when the organisation has
    # them) and each heading of subscription groups, in tree order: the
    # groups below the members group with no groups below them, apart from
    # the magazine's, under the group above each (or the group itself,
    # directly below the members group). None without a members group.
    def subscription_group_columns
      @subscription_group_columns ||= organisation.members_group_id ? group_columns(organisation.members_group_id) : {}
    end

    def group_columns(members)
      joinable = SubscriptionGroups.joinable_groups(groups, members, magazine_group_ids)
      sections = joinable.group_by { |g| g.parent_id == members ? g : groups.parent(g) }
      main = organisation.main_group? ? { "main_group_id" => nil } : {}
      main.merge(sections.to_h { |heading, gs| ["#{Reports.slug(heading.name)}_group_ids", gs.map(&:id)] })
    end

    # As before, blank without an active subscription. With one: its main
    # group, and its groups under each heading, in tree order. (NZFFA's
    # old columns put the marketplace groups first in both lists, took
    # action groups from the reader rather than the subscription, and
    # ordered groups by position.)
    def subscription_group_values(member)
      sub = member.active_subscription
      subscription_group_columns.map do |heading, ids|
        next unless sub
        heading == "main_group_id" ? sub.main_group_id : (ids & sub.group_ids).join(" ")
      end
    end

    # The reader's groups among these, in the reader's order, separated by
    # spaces, as before.
    def ids_in(group_ids, ids) = (group_ids & ids).join(" ")
  end
end
