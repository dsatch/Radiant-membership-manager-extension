module RadiantMembershipManager
  # What a site still needs before people can register, for the Setup page
  # (Readers → Setup), and opening registration. The guided setup
  # (SetupGuide) makes nearly all of it, so each problem comes with the
  # question that puts it right, or the settings page where none does.
  class SetupChecks
    SETTINGS = "settings".freeze
    # The question for each setting the guided setup asks about.
    QUESTIONS = SetupGuide::FIELDS.flat_map { |question, answers| SetupGuide::SETTINGS.slice(*answers).values.map { [_1, question] } }.to_h
                                  .merge(SetupGuideDetails::KEYS.flat_map { |question, keys| keys.map { [_1, question] } }.to_h)
                                  .merge("membership.newsletter_group_id" => "newsletter", "membership.non_members_group_id" => "newsletter",
                                         "membership.members_group_id" => "groups",
                                         "membership.address_needed" => "address", "membership.magazine_group_id" => "magazine").freeze

    def self.open? = OpenToPublic.registration?

    # Until it's opened on the Setup page, registration stays closed, as it
    # would otherwise open once there was an activation email. A site that's
    # open already is left open.
    def self.keep_closed! = (::Radiant::Config["reader.allow_registration?"] = "false" unless open?)

    # What emails need from the organisation's details.
    def self.from_organisation
      organisation = RadiantMembershipManager.organisation
      host = organisation.website && URI(organisation.website).then { |uri| uri.port == uri.default_port ? uri.host : "#{uri.host}:#{uri.port}" }
      { "site.host" => host, "site.name" => organisation.name, "email.name" => organisation.name, "email.address" => organisation.sender_email }
    end

    # Fills them in where they're blank, or still what the details said
    # before they were changed.
    def self.fill_in_from_organisation(before = {})
      from_organisation.each do |key, value|
        now = ::Radiant::Config[key]
        ::Radiant::Config[key] = value if value.present? && value != now && (now.blank? || now == before[key])
      end
    end

    def initialize(guide = SetupGuide.new) = @guide = guide

    def organisation = @organisation ||= RadiantMembershipManager.organisation

    # Whether the guided setup has been gone through, so there's something
    # to check.
    def begun? = RadiantReader::Group.exists?(id: organisation.members_group_id)

    # What stops registration opening, as [where to put it right, sentence].
    def problems
      @problems ||= begin
        settings = Organisation.errors(Settings.values).map { |key, message| [QUESTIONS[key], "#{I18n.t("config.#{key}")} #{message}"] }
        found = settings + SetupGroups.problems(organisation).map { |kind, message| [QUESTIONS[SetupGroups.key(kind)], message] }
        found += price_problems if settings.empty?
        found << ["paying", st("problems.provider_missing")] if provider_missing?
        placed(found + SetupEmails.problems)
      end
    end

    # Worth a look, but not in the way.
    def suggestions
      layout = SetupEmails.layout
      drafts = draft_pages
      placed([(["paying", st("suggestions.no_way_to_pay")] if @guide.paid? && !organisation.bank_account && !organisation.payment_provider),
              (["contact", st("suggestions.not_https")] if organisation.website&.start_with?("http://")),
              (["contact", st("suggestions.no_back_office")] if organisation.back_office_emails.empty?),
              (["design", st("suggestions.layout_content", name: layout.name)] unless SetupEmails.layout_shows_pages?),
              (["design", st("suggestions.layout_signals", name: layout.name)] unless SetupEmails.layout_shows_messages?),
              (["emails", st("suggestions.no_welcome")] unless RadiantReader::Message.functional("welcome")),
              (["content", st("suggestions.drafts", count: drafts.size, pages: drafts.map(&:title).to_sentence)] if drafts.any?)].compact)
    end

    def ready? = problems.empty?

    # Opens registration, if nothing's missing.
    def open! = ready? && (::Radiant::Config["reader.allow_registration?"] = "true").present?

    private

    def st(key, **) = I18n.t("radiant_membership_manager.admin.setup.#{key}", **)

    # A question that isn't being asked can't put it right.
    def placed(found) = found.map { |place, message| [%w[content design].include?(place) || @guide.questions.include?(place) ? place : SETTINGS, message] }

    # The home pages of the members' groups that members can't see yet.
    def draft_pages
      members = RadiantReader::Group.find_by(id: organisation.members_group_id) or return []
      ::Page.where(id: [members, *members.descendants].filter_map(&:homepage_id)).order(:title).reject(&:published?)
    end

    # The levels, magazine and levies together, as the subscription form
    # would find them.
    def price_problems
      Pricing.new(organisation).calculator
      []
    rescue Levels::Invalid => e
      e.errors.map { |key, message| ["levels", "#{price_name(key)} #{message}"] }
    rescue Error, ArgumentError, TypeError => e
      [[SETTINGS, e.message]]
    end

    def price_name(key)
      return st("problems.levels") if key.to_s == "levels"

      key.is_a?(Integer) ? RadiantReader::Group.find_by(id: key)&.name || key : LevelRecord.find_by(key:)&.name.presence || key
    end

    def provider_missing? = !organisation.payment_provider.nil? && !OnlinePayments.providers.key?(organisation.payment_provider)
  end
end
