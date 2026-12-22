module RadiantMembershipManager
  # The messages a group's branch admins write to it (Dean, 22 December
  # 2026): written, previewed, then sent once to one of the group's lists.
  # A draft is its author's; what's been sent, all the group's branch
  # admins see. The group comes from the address, never the form.
  class BranchMessagesController < BranchController
    before_action :find_message, only: %i[show preview]
    before_action :find_draft, only: %i[edit update deliver destroy]

    helper_method :recipients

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
      list = BranchAdmin::LISTS.find { _1 == params[:list] } || "index"
      @message = RadiantReader::Message.new(branch_list: list)
    end

    def edit; end

    def create
      @message = RadiantReader::Message.new(posted_fields)
      @message.write_for_branch(@group, current_reader)
      save_or(:new)
    end

    def update
      @message.assign_attributes(posted_fields)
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
      return refuse("already_sent") unless @message.claim_sending!

      failures = @message.deliver(readers)
      if failures.size == readers.size
        @message.release_sending!
        return refuse("all_failed")
      end

      @message.reader_message_deliveries.create!(target_group_ids: @message.for_past_members? ? [] : [@group.id])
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

    def find_message = @message = drafts.or(messages.where.not(sent_at: nil)).find(params[:id])

    def find_draft
      find_message
      refuse("already_sent") if @message.sent_at
    end

    # Who a list's message goes to: those with a real email address.
    def recipients(list)
      (@recipients ||= {})[list] ||= begin
        ids = rules.readers(list, members, on: Date.current).map(&:id)
        RadiantReader::Reader.where(id: ids).to_a.select { _1.email.present? && _1.has_real_email_address? }.uniq { _1.email.downcase }
      end
    end

    def posted_fields
      params[:message].respond_to?(:permit) ? params[:message].permit(:subject, :body, :branch_list).to_h : {}
    end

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
