module RadiantMembershipManager
  # What RadiantReader::Message gains so group admins can write to their
  # groups. Such a message has an author who is a reader, not one of
  # Radiant's users, and goes to one of the group's lists (GroupAdmin).
  # Every other message is as it was.
  #
  # - Its text is written with the CKEditor extension's small editor, when
  #   that's installed, and cleaned to what the editor's buttons make; or
  #   it's plain, and GroupAdminTextFilter escapes it. Either way neither other
  #   HTML nor Radius tags, which could show members-only pages or other
  #   readers' details, do anything.
  # - It can include one of the group's pages (IncludedPage), after the text
  #   or instead of it. A draft shows the page as it is now; a sent message
  #   keeps it as it was sent.
  # - It's sent by GroupAdminNotifier, so replies go to the author.
  module GroupAdminMessage
    extend ActiveSupport::Concern

    prepended do
      belongs_to :group_admin_author, class_name: "RadiantReader::Reader", optional: true
      belongs_to :group_admin_group, class_name: "RadiantReader::Group", optional: true
      before_validation(if: :group_admin_message?) do
        self.subject = subject.to_s.squish
        self.body = RadiantCkEditorFilter::MemberText.clean(body) if formatted?
      end
      # Layouts show the subject as HTML.
      validates :subject, format: { without: /[<>]/, message: ->(*) { I18n.t("radiant_membership_manager.group_admin_messages.no_angle_brackets") } }, length: { maximum: 255 }, if: :group_admin_message?
      validate(if: :group_admin_message?) do
        errors.delete(:body) if group_admin_page_id
        errors.add(:base, I18n.t("radiant_membership_manager.group_admin_messages.page_unavailable")) if group_admin_page_id_changed? && group_admin_page_id && !page_for_someone?
        errors.add(:base, I18n.t("radiant_membership_manager.group_admin_messages.page_not_for_list")) if group_admin_page_id && page_for_someone? && !included_page
      end
      validates :group_admin_list, inclusion: { in: :group_admin_lists }, if: :group_admin_message?
    end

    # Set while an administrator sends a message to newsletter subscribers,
    # so it has the unsubscribe link (Engine.add_delivery_options).
    attr_accessor :to_newsletter_subscribers

    # What was written, without the page.
    def filtered_text = filter.filter(body.to_s)

    def filtered_body
      return super unless group_admin_message? && group_admin_page_id

      [filtered_text, sent_at ? group_admin_page_html : page_html].compact_blank.join("\n<hr>\n")
    end

    # The page, while it's one the group can still include.
    def included_page = IncludedPage.find(group_admin_group, group_admin_page_id, friends: friends_audience)

    # Friends don't see the pages only members do, so the page has to be
    # one they can.
    def friends_audience = (GroupFriends.group_for(group_admin_group) if to_friends?)
    def page_for_someone?
      [nil, GroupFriends.shown_for(group_admin_group)].uniq.any? { IncludedPage.find(group_admin_group, group_admin_page_id, friends: _1) }
    end

    # The group's lists: its friends too, when it has a friends group.
    def group_admin_lists = GroupFriends.shown_for(group_admin_group) ? [*GroupAdmin::LISTS, GroupAdmin::FRIENDS] : GroupAdmin::LISTS

    def page_html
      page = included_page or return
      IncludedPage.html(page, website: RadiantMembershipManager.organisation.website,
                              link_text: I18n.t("radiant_membership_manager.group_admin_messages.read_on_website"))
    end

    # Keeps the page as it's about to be sent. False if it can't be.
    def keep_page!
      return true unless group_admin_page_id
      return false unless (html = page_html)

      self.class.unscoped.where(id:, sent_at: nil).update_all(group_admin_page_html: html)
      true
    end

    def group_admin_message? = group_admin_group_id.present?
    def to_friends? = group_admin_message? && group_admin_list == GroupAdmin::FRIENDS

    # Whether it goes to people outside the group: past members or friends.
    def outside_group? = group_admin_message? && group_admin_list != "index"

    # Whether there's an editor to write with.
    def self.editor? = defined?(RadiantCkEditorFilter::MemberText) ? true : false

    # Whether the text came from the editor. Once it has, it stays so.
    def formatted? = GroupAdminMessage.editor? && filter_id == ::MemberTextFilter.filter_name
    def formatted!
      self.filter_id = ::MemberTextFilter.filter_name if GroupAdminMessage.editor?
    end

    def write_for_group(group, author)
      self.group_admin_group = group
      self.group_admin_author = author
      self.filter_id = GroupAdminTextFilter.filter_name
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
    # members or friends shouldn't be.
    def published! = outside_group? ? true : super

    def deliver_to(reader, sender = nil)
      return super unless group_admin_message? || to_newsletter_subscribers

      (group_admin_message? ? GroupAdminNotifier : NewsletterNotifier).reader_message(reader, self, sender).deliver_now
      record_delivery(reader)
      true
    rescue StandardError => e
      Rails.logger.warn "Message #{id} wasn't sent to reader #{reader.id}: #{e.class}: #{e.message}"
      false
    end

    def preview(reader = nil)
      return super unless group_admin_message?

      GroupAdminNotifier.reader_message(reader || group_admin_author || possible_readers.first, self).message
    end
  end
end
