module RadiantMembershipManager
  # The email of a group admin's message: the reader extension's, in the
  # same layout, from the site's own address, so mail servers trust it,
  # but in the author's and group's names, and with replies to the author.
  class GroupAdminNotifier < NewsletterNotifier
    # The reader's notifier takes the sender's name and address from
    # created_by when the settings have none.
    class Authored < SimpleDelegator
      def created_by = super || group_admin_author || ::User.new(name: "", email: ::Radiant::Config["email.address"])
    end

    def reader_message(reader, message, sender = nil)
      @group_admin_message = message
      super(reader, Authored.new(message), sender)
    end

    def mail(headers = {}, &)
      author, group = @group_admin_message.group_admin_author, @group_admin_message.group_admin_group
      name = [author&.name, group&.name].compact.join(", ")
      address = Mail::Address.new(headers[:from].to_s[/<([^>]*)>\z/, 1])
      address.display_name = name
      headers = headers.merge(from: address.format)
      headers[:reply_to] = author.email if author && author.email.present?
      super
    end
  end
end
