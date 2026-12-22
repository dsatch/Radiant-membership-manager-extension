module RadiantMembershipManager
  # The email of a branch admin's message: the reader extension's, in the
  # same layout, from the site's own address, so mail servers trust it,
  # but in the author's and group's names, and with replies to the author.
  class BranchNotifier < RadiantReader::ReaderNotifier
    # The reader's notifier takes the sender's name and address from
    # created_by when the settings have none.
    class Authored < SimpleDelegator
      def created_by = super || branch_author || ::User.new(name: "", email: ::Radiant::Config["email.address"])
    end

    def reader_message(reader, message, sender = nil)
      @branch_message = message
      super(reader, Authored.new(message), sender)
    end

    def mail(headers = {}, &)
      author, group = @branch_message.branch_author, @branch_message.branch_group
      name = [author&.name, group&.name].compact.join(", ")
      address = Mail::Address.new(headers[:from].to_s[/<([^>]*)>\z/, 1])
      address.display_name = name
      headers = headers.merge(from: address.format)
      headers[:reply_to] = author.email if author && author.email.present?
      super
    end
  end
end
