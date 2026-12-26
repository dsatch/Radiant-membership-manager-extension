module RadiantMembershipManager
  # A group's friends (GroupFriends), for its group admins: registering
  # one, and removing one. Only someone new can be registered: anyone
  # already on the site is an administrator's to add. They're activated
  # at once, as when a secretary registers someone, with a password nobody
  # knows, and emailed a link to choose their own.
  class GroupAdminFriendsController < GroupAdminBaseController
    FIELDS = %i[forename surname email phone mobile post_line1 post_line2 post_city post_province post_country postcode].freeze

    before_action :require_friends_group
    helper_method :organisation

    def new
      @friend = RadiantReader::Reader.new
      @newsletter = true
    end

    def create
      @friend = RadiantReader::Reader.new(posted_fields)
      @newsletter = params[:newsletter] == "1"
      @friend.password = @friend.password_confirmation = RadiantReader::Passwords.friendly_token
      @friend.activated_at = Time.current
      return refuse unless register

      flash[:notice] = mt("friends.registered", name: @friend.name, group: @group.name)
      flash[:error] = mt("friends.not_emailed", email: @friend.email) unless invite
      redirect_to group_admin_friends_path(@group), status: :see_other
    end

    # Takes them out of the group's friends. Their account stays.
    def destroy
      friend = RadiantReader::Reader.in_any_group([friends_group]).find_by!(membership_id: params[:membership_id])
      RadiantReader::Membership.where(reader_id: friend.id, group_id: friends_group.id).destroy_all
      flash[:notice] = mt("friends.removed", name: friend.name, group: @group.name)
      redirect_to group_admin_friends_path(@group), status: :see_other
    end

    private

    def require_friends_group
      raise ActiveRecord::RecordNotFound unless friends_group
    end

    def posted_fields = params[:reader].respond_to?(:permit) ? params[:reader].permit(*FIELDS).to_h : {}

    def register
      RadiantReader::Reader.transaction do
        next false unless @friend.save

        @friend.group_ids = [friends_group.id, *(organisation.newsletter_group_id if @newsletter)].compact
        RegisteredGroup.add(@friend)
        true
      end
    end

    def refuse
      if @friend.errors.details[:email].any? { %i[taken taken_by_author].include?(_1[:error]) }
        @friend.errors.delete(:email)
        @friend.errors.add(:base, mt("friends.already_registered"))
      end
      render :new, status: :unprocessable_entity
    end

    def invite
      MembershipMailer.friend_registered(@friend, group: @group, by: current_reader).deliver_now
      true
    rescue StandardError => e
      Rails.logger.warn "Friend #{@friend.id} wasn't emailed: #{e.class}: #{e.message}"
      false
    end
  end
end
