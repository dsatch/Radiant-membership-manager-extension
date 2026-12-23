module RadiantMembershipManager
  # What the branch admin pages share: they need a signed-in reader who is
  # one of the group's branch admins (BranchGroups), checked on every
  # page, as before.
  class BranchController < RadiantReader::ApplicationController
    helper RadiantMembershipManager::MembershipHelper, RadiantMembershipManager::ReaderLinksHelper

    helper_method :rules
    before_action :require_reader
    before_action :require_branch_admin
    before_action :expires_now

    private

    def organisation = RadiantMembershipManager.organisation
    def rules = @rules ||= BranchAdmin.new(organisation:, group: @group, friends_group_id: friends_group&.id)
    def friends_group = defined?(@friends_group) ? @friends_group : @friends_group = GroupFriends.shown_for(@group)
    def members = @members ||= BranchGroups.members(@group, friends: friends_group)
    def mt(key, **values) = t("radiant_membership_manager.#{key}", **organisation.interpolations, **values)

    def require_branch_admin
      @group = RadiantReader::Group.find(params[:group_id])
      return if BranchGroups.allowed?(@group, current_reader)

      raise RadiantReader::ReaderError::AccessDenied, mt("branch_admin.access_denied")
    end

    # Someone turned away from a download is shown a page.
    def login_required(error) = as_page { super }
    def access_denied(error) = as_page { super }

    def as_page
      request.format = :html
      yield
    end
  end
end
