module RadiantMembershipManager
  # The messages a group's branch admins write to it (Dean, 22 December
  # 2026): written, previewed, then sent once to one of the group's lists.
  # A draft is its author's; what's been sent, all the group's branch
  # admins see. The group comes from the address, never the form.
  class BranchMessagesController < BranchController
    before_action :find_message, only: %i[show preview]
    before_action :find_draft, only: %i[edit update deliver destroy]

    helper_method :recipients, :organisation, :pages

    def index
      @drafts = drafts
      @sent = sent.to_a
      @sent_counts = RadiantReader::MessageReader.delivered.where(message_id: @sent.map(&:id)).group(:message_id).count
    end

    def show; end

    # The email as the branch admin would get it, for the frame on its
    # page: with their own details, never a member's.
    def preview
      @email = @message.preview(current_reader)
      render layout: false
    end

    def new
      list = rules.lists.find { _1 == params[:list] } || "index"
      @message = RadiantReader::Message.new(branch_list: list)
    end

    def edit; end

    def create
      @message = RadiantReader::Message.new(posted_fields)
      @message.write_for_branch(@group, current_reader)
      written_with_editor
      save_or(:new)
    end

    def update
      @message.assign_attributes(posted_fields)
      written_with_editor
      save_or(:edit)
    end

    def destroy
      @message.destroy
      flash[:notice] = mt("branch_messages.deleted")
      redirect_to branch_messages_path(@group), status: :see_other
    end

    # Sends it, once: a second press of the button finds it already sent.
    def deliver
      readers = recipients(@message.branch_list)
      return refuse("no_recipients") if readers.empty?
      return refuse("page_unavailable") unless @message.keep_page!
      return refuse("already_sent") unless @message.claim_sending!

      failures = @message.deliver(readers)
      if failures.size == readers.size
        @message.release_sending!
        return refuse("all_failed")
      end

      @message.reader_message_deliveries.create!(target_group_ids: @message.outside_group? ? [] : [@group.id])
      flash[:notice] = mt("branch_messages.sent", count: readers.size - failures.size)
      if failures.any?
        flash[:error] = mt("branch_messages.some_failed", count: failures.size,
                                                          names: failures.first(10).map(&:name).to_sentence)
      end
      redirect_to branch_message_path(@group, @message), status: :see_other
    end

    private

    def messages = RadiantReader::Message.where(branch_group_id: @group.id)
    def drafts = messages.where(sent_at: nil, branch_author_id: current_reader.id)
    def sent = messages.where.not(sent_at: nil).reorder(sent_at: :desc).includes(:branch_author)

    # The group's pages a message can include, as [label, id]. Where the
    # group has friends, the label says when they or members can't see one.
    def pages
      @pages ||= begin
        for_members = IncludedPage.offered(@group).to_a
        for_friends = friends_group ? IncludedPage.offered(@group, friends: friends_group).to_a : for_members
        (for_members | for_friends).map do |page|
          only = if !for_friends.include?(page) then mt("branch_messages.members_only")
                 elsif !for_members.include?(page) then mt("branch_messages.friends_only")
                 end
          ["#{page.title} (#{page.path})#{" - #{only}" if only}", page.id]
        end
      end
    end

    def find_message = @message = drafts.or(messages.where.not(sent_at: nil)).find(params[:id])

    def find_draft
      find_message
      refuse("already_sent") if @message.sent_at
    end

    # Who a list's message goes to: those on it who get newsletters, and
    # all the group's branch admins, whether or not they're on the list.
    # Nobody without a real email address; and nobody at all when that
    # leaves no one from the list.
    def recipients(list)
      return [] unless rules.lists.include?(list)

      (@recipients ||= {})[list] ||= begin
        admin_ids = BranchGroups.admin_ids(@group)
        listed = with_real_addresses(rules.emailable(list, members, admin_ids:, on: Date.current).map(&:id))
        listed.empty? ? [] : (listed + with_real_addresses(admin_ids)).uniq { _1.email.downcase }
      end
    end

    def with_real_addresses(ids)
      RadiantReader::Reader.where(id: ids).to_a.select { _1.email.present? && _1.has_real_email_address? }
    end

    def posted_fields
      params[:message].respond_to?(:permit) ? params[:message].permit(:subject, :body, :branch_list, :branch_page_id).to_h : {}
    end

    # The editor's form says so; without JavaScript the text box is plain.
    def written_with_editor = (@message.formatted! if params[:formatted] == "1")

    def save_or(form)
      return redirect_to(branch_message_path(@group, @message), status: :see_other) if @message.save

      render form, status: :unprocessable_entity
    end

    def refuse(reason)
      flash[:error] = mt("branch_messages.#{reason}")
      redirect_to branch_message_path(@group, @message), status: :see_other
    end
  end
end
