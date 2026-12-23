require "date"

module RadiantMembershipManager
  # Puts readers in the groups their subscriptions give them, as NZFFA's
  # "Re-apply subscription groups" button (Admin::SubscriptionsController
  # #reapply_subscription_groups) and AppliesSubscriptionGroups did
  # (bf0b6f3). The engine saves the groups and shows the log.
  #
  # The groups come from settings and the group tree, as Dean decided:
  # the members group and every group below it (NZFFA named the marketplace
  # group, its "full membership" group, the three magazine groups, and the
  # branches and action groups), the magazine's groups, and the past
  # members, non-renewed members and resigned groups. NZFFA's separate
  # non-renewed marketplace members group, and moving lapsed marketplace
  # members to the marketplace newsletter, are dropped, as Dean decided.
  class ReapplyGroups
    # group_ids: reader id => their groups afterwards, for every reader
    # given. log: what the button showed.
    Result = Data.define(:group_ids, :log, :non_renewed_reader_ids)

    attr_reader :organisation, :groups, :magazine_group_ids

    # groups: the reader groups (Groups). magazine_group_ids: the magazine
    # tiers' groups.
    def initialize(organisation:, groups:, magazine_group_ids: [])
      raise ArgumentError, "re-applying subscription groups needs the members group" unless organisation.members_group_id
      @organisation = organisation
      @groups = groups
      @magazine_group_ids = magazine_group_ids.to_a.freeze
    end

    # The groups a subscription gives, which the button takes away first:
    # the members group, every group below it, and the magazine's.
    def subscription_group_ids
      @subscription_group_ids ||= [organisation.members_group_id, *groups.ids_below(organisation.members_group_id),
                                   *magazine_group_ids].uniq.freeze
    end

    def resigned?(group_ids) = !organisation.resigned_group_id.nil? && group_ids.include?(organisation.resigned_group_id)

    # A reader's groups once their active subscription applies, as when
    # it's paid: out of the past members, non-renewed members, resigned
    # and non-members groups, and into the members group and the
    # subscription's groups (its subscription groups and magazine group).
    # The non-members group is NZFFA's small-scale forest grower
    # newsletter (255), which the old code took members out of, as Dean
    # decided.
    #
    # They stop being a friend of any group they've joined.
    def apply(group_ids, subscription_group_ids)
      status = [organisation.past_members_group_id, organisation.non_renewed_members_group_id, organisation.resigned_group_id,
                organisation.non_members_group_id].compact
      given = [organisation.members_group_id, *subscription_group_ids]
      (group_ids - status - groups.friends_ids(given)) | given
    end

    # The friends groups a reader can't be in: those of the groups they're
    # in, and of any a paid subscription has given them, since a past
    # member isn't a friend.
    def ended_friendships(group_ids, subscriptions, on:)
      paid = subscriptions.select { |s| s.paid? && s.begins_on <= on }
      groups.friends_ids([*group_ids, *(organisation.members_group_id if paid.any?), *paid.flat_map(&:group_ids)].uniq)
    end

    # A reader's groups with their subscription's taken away, and into the
    # past members group if they ever had a paid subscription.
    def remove(group_ids, ever_paid:)
      kept = group_ids - subscription_group_ids
      ever_paid && organisation.past_members_group_id ? kept | [organisation.past_members_group_id] : kept
    end

    # The button, for every reader (Members::Member) on a day. As before,
    # resigned readers are left alone; everyone else has their
    # subscription's groups taken away and, with an active subscription,
    # given back. Then the non-renewed members group is rebuilt: everyone
    # with any subscription that expired last calendar year (its query
    # left out one expiring on 1 January), who hasn't an active one and
    # hasn't resigned. Without the non-renewed members group setting,
    # there's nothing to rebuild.
    def call(members, on: Date.today)
      log = +""
      after = members.to_h do |m|
        before = m.reader.group_ids.uniq
        next [m.reader.id, before] if resigned?(before)
        ids = remove(before, ever_paid: m.subscriptions.any?(&:paid?))
        ids = apply(ids, m.active_subscription.group_ids) if m.active_subscription
        ids -= ended_friendships(ids, m.subscriptions, on:)
        removed, added = before - ids, ids - before
        log << "Removed #{removed.inspect} from reader_id: #{m.reader.id}\n" unless removed.empty?
        log << "Added #{added.inspect} to reader_id: #{m.reader.id}\n" if added.any?
        [m.reader.id, ids]
      end
      group = organisation.non_renewed_members_group_id
      return Result.new(group_ids: after, log:, non_renewed_reader_ids: []) unless group

      log << "Rebuilding non-renewed members groups ...\n"
      year = on.year - 1
      non_renewed = members.select do |m|
        m.subscriptions.any? { |s| s.expires_on > Date.new(year, 1, 1) && s.expires_on <= Date.new(year, 12, 31) } &&
          m.active_subscription.nil? && !resigned?(after[m.reader.id])
      end.map { |m| m.reader.id }
      after = after.to_h { |id, ids| [id, non_renewed.include?(id) ? ids | [group] : ids - [group]] }
      log << "Added #{non_renewed.size} readers to non_renewed_members group\n"
      Result.new(group_ids: after, log:, non_renewed_reader_ids: non_renewed)
    end
  end
end
