module RadiantMembershipManager
  module Admin
    # The "Add a friends group" button on a reader group's page
    # (GroupFriends). Administrators only, as the reader's admin pages are.
    class GroupFriendsController < ::ApplicationController
      include RadiantReader::AdminPages

      def create
        group = RadiantReader::Group.find(params[:id])
        friends = GroupFriends.create!(group)
        flash[:notice] = t("radiant_membership_manager.admin.groups.friends.added", name: friends.name)
        redirect_to admin_group_url(friends), status: :see_other
      rescue GroupFriends::CannotHaveFriends
        flash[:error] = t("radiant_membership_manager.admin.groups.friends.not_offered")
        redirect_to admin_group_url(group), status: :see_other
      rescue ActiveRecord::RecordInvalid => e
        flash[:error] = e.record.errors.full_messages.to_sentence
        redirect_to admin_group_url(group), status: :see_other
      end
    end
  end
end
