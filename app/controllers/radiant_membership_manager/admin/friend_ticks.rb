module RadiantMembershipManager
  module Admin
    # On a reader's admin page, says so when a friends group was ticked for
    # someone who can't be a friend of that group (GroupFriends).
    module FriendTicks
      def create = super.tap { note_refused_friends }
      def update = super.tap { note_refused_friends }

      private

      def note_refused_friends
        ticked = params[:reader].respond_to?(:[]) ? Array(params[:reader][:group_ids]).map(&:to_i) : []
        return unless model&.persisted? && response.redirect?

        refused = RadiantReader::Group.where(id: ticked, friends: true).where.not(id: model.memberships.reload.map(&:group_id))
        return if refused.empty?

        flash[:error] = t("radiant_membership_manager.friends.not_a_friend", name: model.name, groups: refused.map(&:name).to_sentence)
      end
    end
  end
end
