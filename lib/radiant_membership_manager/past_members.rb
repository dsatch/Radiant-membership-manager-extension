require "date"
require "radiant_membership_manager/groups"
require "radiant_membership_manager/members"

module RadiantMembershipManager
  # The past members report: readers with no active subscription who are
  # still in the members group or a group below it, so keep access they no
  # longer pay for,
  # with the expiry date of their last subscription. Ported from NZFFA's
  # Admin::ReportsController#past_members_no_subscription (bf0b6f3, in the
  # extension since its 2015 import).
  #
  # The member-only groups are the members group (membership.members_group_id)
  # and every group below it, at any depth, as Dean decided; the old report
  # had 36 group ids in its code, NZFFA's members group (232) among them.
  # The engine offers the report only when that setting is set.
  class PastMembers
    COLUMNS = %w[name email expired_on group_ids].freeze

    attr_reader :organisation, :groups

    # groups: the reader groups (Groups).
    def initialize(organisation:, groups:)
      raise ArgumentError, "the past members report needs the members group" unless organisation.members_group_id
      @organisation = organisation
      @groups = groups
    end

    def member_only_group_ids = [organisation.members_group_id, *groups.ids_below(organisation.members_group_id)]

    # As before: every reader given (Members::Member) without an active
    # subscription who is in any member-only group, in the order given
    # (the old report's was by name, as the reader extension orders
    # readers), whatever their status or resignation.
    def rows(members)
      ids = member_only_group_ids
      listed = members.select { |m| m.active_subscription.nil? && m.reader.group_ids.intersect?(ids) }
      [[*Reports.id_columns(organisation), *COLUMNS], *listed.map { |m| row(m, ids) }]
    end

    def csv(members) = Reports.csv(rows(members))

    # The download's file name, such as
    # nzffa_past_members_no_subscription_2026-12-14.csv. (The old one had
    # the time too, with colons, and closed its quotes before ".csv".)
    def filename(on:) = Reports.filename(organisation.short_name, "past_members_no_subscription", on:)

    private

    # As before: the name as NZFFA's readers gave it, forename and surname
    # with runs of spaces squeezed, or else what the site calls them; the
    # expiry of the reader's last subscription by id, whatever it was
    # (cancelled or unpaid included); and the member-only groups they're
    # in, in their order.
    def row(member, ids)
      r = member.reader
      name = present?(r.forename) && present?(r.surname) ? "#{r.forename} #{r.surname}".squeeze(" ") : r.name
      last = member.subscriptions.max_by(&:id)
      [*Reports.ids(r, organisation), name, r.email, last&.expires_on&.iso8601, (r.group_ids & ids).join(" ")]
    end

    def present?(text) = !text.to_s.strip.empty?
  end
end
