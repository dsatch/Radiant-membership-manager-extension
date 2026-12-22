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
  # - It can include one of the group's pages (IncludedPage), after the text
  #   or instead of it. A draft shows the page as it is now; a sent message
  #   keeps it as it was sent.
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
      validate(if: :branch_message?) do
        errors.delete(:body) if branch_page_id
        errors.add(:base, I18n.t("radiant_membership_manager.branch_messages.page_unavailable")) if branch_page_id_changed? && branch_page_id && !included_page
      end
      validates :branch_list, inclusion: { in: BranchAdmin::LISTS }, if: :branch_message?
    end

    # What was written, without the page.
    def filtered_text = filter.filter(body.to_s)

    def filtered_body
      return super unless branch_message? && branch_page_id

      [filtered_text, sent_at ? branch_page_html : page_html].compact_blank.join("\n<hr>\n")
    end

    # The page, while it's one the group can still include.
    def included_page = IncludedPage.find(branch_group, branch_page_id)

    def page_html
      page = included_page or return
      IncludedPage.html(page, website: RadiantMembershipManager.organisation.website,
                              link_text: I18n.t("radiant_membership_manager.branch_messages.read_on_website"))
    end

    # Keeps the page as it's about to be sent. False if it can't be.
    def keep_page!
      return true unless branch_page_id
      return false unless (html = page_html)

      self.class.unscoped.where(id:, sent_at: nil).update_all(branch_page_html: html)
      true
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
