module RadiantMembershipManager
  # What RadiantReader::Message gains so branch admins can write to their
  # groups. Such a message has an author who is a reader, not one of
  # Radiant's users, and goes to one of the group's lists (BranchAdmin).
  # Every other message is as it was.
  #
  # - Its text is written with the CKEditor extension's small editor, when
  #   that's installed, and cleaned to what the editor's buttons make; or
  #   it's plain, and BranchTextFilter escapes it. Either way neither other
  #   HTML nor Radius tags, which could show members-only pages or other
  #   readers' details, do anything.
  # - It's sent by BranchNotifier, so replies go to the author.
  module BranchMessage
    extend ActiveSupport::Concern

    prepended do
      belongs_to :branch_author, class_name: "RadiantReader::Reader", optional: true
      belongs_to :branch_group, class_name: "RadiantReader::Group", optional: true
      before_validation(if: :branch_message?) do
        self.subject = subject.to_s.squish
        self.body = RadiantCkEditorFilter::MemberText.clean(body) if formatted?
      end
      # Layouts show the subject as HTML.
      validates :subject, format: { without: /[<>]/, message: ->(*) { I18n.t("radiant_membership_manager.branch_messages.no_angle_brackets") } }, length: { maximum: 255 }, if: :branch_message?
      validates :branch_list, inclusion: { in: BranchAdmin::LISTS }, if: :branch_message?
    end

    def branch_message? = branch_group_id.present?
    def for_past_members? = branch_message? && branch_list != "index"

    # Whether there's an editor to write with.
    def self.editor? = defined?(RadiantCkEditorFilter::MemberText) ? true : false

    # Whether the text came from the editor. Once it has, it stays so.
    def formatted? = BranchMessage.editor? && filter_id == ::MemberTextFilter.filter_name
    def formatted!
      self.filter_id = ::MemberTextFilter.filter_name if BranchMessage.editor?
    end

    def write_for_branch(group, author)
      self.branch_group = group
      self.branch_author = author
      self.filter_id = BranchTextFilter.filter_name
      self.groups = [group]
    end

    # Marks it as sent, unless it has been: true for only one of two
    # requests at once.
    def claim_sending!
      claimed = self.class.unscoped.where(id:, sent_at: nil).update_all(sent_at: Time.current) == 1
      reload if claimed
      claimed
    end

    def release_sending!
      self.class.unscoped.where(id:).update_all(sent_at: nil)
      reload
    end

    # Published messages are listed with their group's, which one to past
    # members shouldn't be.
    def published! = for_past_members? ? true : super

    def deliver_to(reader, sender = nil)
      return super unless branch_message?

      BranchNotifier.reader_message(reader, self, sender).deliver_now
      record_delivery(reader)
      true
    rescue StandardError => e
      Rails.logger.warn "Branch message #{id} wasn't sent to reader #{reader.id}: #{e.class}: #{e.message}"
      false
    end

    def preview(reader = nil)
      return super unless branch_message?

      BranchNotifier.reader_message(reader || branch_author || possible_readers.first, self).message
    end
  end
end
