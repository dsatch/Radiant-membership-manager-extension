module RadiantMembershipManager
  # The reader extension's email of a message, with a link to unsubscribe
  # from newsletters (UnsubscribeLink).
  class NewsletterNotifier < RadiantReader::ReaderNotifier
    def reader_message(reader, message, sender = nil)
      @newsletter_reader = reader
      super
    end

    def mail(headers = {}, &) = super(UnsubscribeLink.add_to(headers, @newsletter_reader), &)
  end
end
