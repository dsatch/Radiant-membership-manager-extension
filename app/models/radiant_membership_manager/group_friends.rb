module RadiantMembershipManager
  # A group's friends (Dean, 24 December 2026): people who are registered
  # but haven't joined it, in a reader group of their own below it, marked
  # as its friends. Someone is a friend of a group or a member of it, never
  # both, and once they've joined they're a member or a past member, not a
  # friend again. It goes by group: a member of one can be a friend of
  # another.
  #
  # The setting membership.features.group_friends? shows them; the rule
  # holds, and friends groups stay out of the subscription groups
  # (Pricing#tree), whether or not it's on.
  module GroupFriends
    class CannotHaveFriends < Error; end

    module_function

    def on? = RadiantMembershipManager.organisation.feature?(:group_friends)

    # The group's friends group, if it has one.
    def group_for(group) = RadiantReader::Group.find_by(friends: true, ancestry: group.child_ancestry)

    # The same, while the feature is on: what branch admins see.
    def shown_for(group) = (group_for(group) if on?)

    # A group that isn't a heading or itself a friends group, and has none.
    def offered?(group) = on? && !group.friends? && group.children.none?

    # Makes the group's friends group, named after it. An administrator can
    # rename it.
    def create!(group)
      raise CannotHaveFriends unless offered?(group)

      name = I18n.t("radiant_membership_manager.friends.group_name", group: group.name)
      RadiantReader::Group.create!(name:, parent: group, friends: true)
    end

    # Whether a reader is a member of the group, or has been: in it now, or
    # ever paid for a subscription that included it. (Every subscription
    # includes the members group.)
    def joined?(reader_id, group)
      return true if RadiantReader::Membership.exists?(reader_id:, group_id: group.id)

      paid = Subscription.joins(:order).where(reader_id:, begins_on: ..Date.current).where.not(orders: { paid_on: nil })
      return paid.exists? if group.id == RadiantMembershipManager.organisation.members_group_id

      GroupSubscription.exists?(group_id: group.id, subscription_id: paid.select(:id))
    end

    # On RadiantReader::Membership: joining a group ends the friendship,
    # however the reader is put in it, and a member or past member put in
    # its friends doesn't stay there.
    module Memberships
      extend ActiveSupport::Concern

      included { after_create :friend_or_member }

      private

      def friend_or_member
        return unless group && reader_id

        if group.friends?
          self.class.where(id:).delete_all if group.parent && GroupFriends.joined?(reader_id, group.parent)
        elsif (friends = GroupFriends.group_for(group))
          self.class.where(reader_id:, group_id: friends.id).delete_all
        end
      end
    end
  end
end
