module RadiantMembershipManager
  # The setup wizard's emails: a draft of each the site needs, to change
  # and save as an ordinary message. One the site has already is left as it
  # is, and changed under Readers → Messages.
  class SetupEmails
    FUNCTIONS = %w[activation password_reset welcome].freeze
    # The link each is no use without.
    LINKS = { "activation" => "<r:recipient:activation_url />", "password_reset" => "<r:recipient:repassword_url />" }.freeze

    Draft = Data.define(:function, :message, :subject, :body)

    attr_reader :errors

    def self.st(key, **) = I18n.t("radiant_membership_manager.admin.setup.#{key}", **)

    def self.problems
      found = LINKS.keys.reject { RadiantReader::Message.functional(_1) }.map { st("problems.no_message", name: st("emails.names.#{_1}")) }
      found << st("problems.no_sender") if ::Radiant::Config["email.address"].blank?
      found << st("problems.no_host") if ::Radiant::Config["site.host"].blank?
      found << st("problems.no_layout") unless layout
      found
    end

    def self.layout = ::Layout.find_by(name: ::Radiant::Config["reader.layout"].presence)

    # Whether members' pages would show in the layout, as far as its own
    # content says: a snippet or an outer layout may show them instead.
    def self.layout_shows_pages? = layout_has?(/<r:content\b(?![^>]*part=["'](?!body))/)
    def self.layout_shows_messages? = layout_has?(/<r:content\b[^>]*part=["']signals/)

    def self.layout_has?(tag) = layout.nil? || layout.content.to_s.match?(Regexp.union(tag, /<r:(snippet|inside_layout)\b/))

    def initialize(posted = nil)
      @posted = posted
      @errors = []
    end

    def drafts
      @drafts ||= FUNCTIONS.map do |function|
        posted = @posted&.dig(function)
        words = ->(part) { posted ? posted[part].to_s : draft(function, part) }
        Draft.new(function:, message: RadiantReader::Message.functional(function), subject: words[:subject].strip, body: words[:body].strip)
      end
    end

    # A draft whose subject and body are both cleared isn't saved.
    def save
      drafts.reject(&:message).each do |draft|
        next if draft.subject.empty? && draft.body.empty?

        name = st("emails.names.#{draft.function}")
        link = LINKS[draft.function]
        next errors << st("emails.errors.incomplete", name:) if draft.subject.empty? || draft.body.empty?
        next errors << st("emails.errors.no_link", name:, link:) if link && !draft.body.include?(link.delete_suffix(" />"))

        RadiantReader::Message.create!(subject: draft.subject, body: draft.body, function_id: draft.function)
      end
      errors.empty?
    end

    # Sends one to whoever is signed in to the admin, as a reader would get
    # it, without recording it as sent.
    def self.send_test(function, user)
      message = RadiantReader::Message.functional(function) or return
      RadiantReader::ReaderNotifier.reader_message(RadiantReader::Reader.for_user(user), message).deliver_now
    end

    private

    def st(...) = self.class.st(...)

    # The organisation's name goes into HTML and Radius, so as plain text.
    def draft(function, part)
      name = RadiantMembershipManager.organisation.name.to_s
      st("emails.drafts.#{function}.#{part}", name: part == :body ? ERB::Util.html_escape(name) : name)
    end
  end
end
