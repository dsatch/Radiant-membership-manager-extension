module RadiantMembershipManager
  # The setup wizard for a new organisation (Readers → Setup; Dean, 24
  # December 2026): a checklist of steps, each saving to the ordinary
  # settings, groups, levels and messages, so there's nothing here to keep
  # in step with them, and any of it can be changed later in its own place.
  #
  # This says what each step has, and what's still missing. Each step's
  # own work is SetupGroups, SetupPrices, SetupEmails and SetupOfficers.
  class SetupWizard
    STEPS = %w[organisation features groups prices payments emails officers open].freeze

    # Steps with nothing that must be filled in.
    OPTIONAL = %w[features officers].freeze

    # The settings each step's form shows, and may save.
    KEYS = {
      "organisation" => %w[membership.name membership.short_name membership.website membership.contact_email membership.sender_email
                           membership.reply_to_email membership.back_office_emails membership.postal_address membership.phone
                           membership.logo_url membership.member_id_label membership.placeholder_email_domain],
      "features" => %w[membership.take_payments? membership.new_members_need_approval? membership.rules_path
                       membership.features.levels? membership.features.main_group? membership.main_group_label
                       membership.features.magazine? membership.features.donations? membership.features.group_friends?
                       membership.features.subscription_on_details?],
      "prices" => %w[membership.currency membership.financial_year_end membership.tax_name membership.tax_label membership.tax_number],
      "payments" => %w[membership.bank_account membership.direct_credit_note membership.payment_provider
                       membership.surcharge_percent membership.surcharge_account_code],
      "emails" => %w[reader.layout membership.after_signup_path site.host email.name email.address email.layout],
      "officers" => %w[membership.group_roles]
    }.freeze

    # Special cases are left for the settings page.
    MAGAZINE_KEYS = Settings::SECTIONS.fetch(:magazine) - %w[membership.pricing.complimentary_magazine_codes]
    DONATION_KEYS = Settings::SECTIONS.fetch(:donations)
    XERO_KEYS = %w[membership.xero.invoices_since membership.xero.payment_methods].freeze

    # The step a setting's problem belongs to, for one the forms don't show.
    SECTION_STEPS = { organisation: "organisation", features: "features", joining: "features", prices: "prices", magazine: "prices", groups: "groups",
                      donations: "payments", payments_and_printing: "payments", xero: "payments", reports: "groups" }.freeze

    def self.open? = OpenToPublic.registration?

    # Until it's opened at the last step, registration stays closed, as it
    # would otherwise open once there was an activation email. A site that's
    # open already is left open.
    def self.keep_closed! = (::Radiant::Config["reader.allow_registration?"] = "false" unless open?)

    # What the emails need from the organisation's details, where it's blank.
    def self.fill_in_from_organisation
      organisation = RadiantMembershipManager.organisation
      host = organisation.website && URI(organisation.website).then { |uri| uri.port == uri.default_port ? uri.host : "#{uri.host}:#{uri.port}" }
      { "site.host" => host, "site.name" => organisation.name, "email.name" => organisation.name,
        "email.address" => organisation.sender_email }.each do |key, value|
        ::Radiant::Config[key] = value if value && ::Radiant::Config[key].blank?
      end
    end

    def organisation = @organisation ||= RadiantMembershipManager.organisation

    def keys(step)
      keys = KEYS.fetch(step, [])
      keys += MAGAZINE_KEYS if step == "prices" && organisation.magazine?
      keys += DONATION_KEYS if step == "payments" && organisation.donations?
      keys += XERO_KEYS if step == "payments" && XeroApi.configured?
      keys
    end

    # What stops registration opening, as sentences, by step.
    def problems
      @problems ||= STEPS.to_h { [_1, []] }.tap do |all|
        settings_problems.each { |step, message| all[step] << message }
        all["groups"].concat(SetupGroups.problems(organisation))
        all["prices"].concat(price_problems) if all["prices"].empty?
        all["payments"] << st("problems.provider_missing") if provider_missing?
        all["emails"].concat(SetupEmails.problems)
      end
    end

    # Worth a look, but not in the way.
    def suggestions
      all = []
      all << ["payments", st("suggestions.no_way_to_pay")] unless organisation.bank_account || organisation.payment_provider || !organisation.take_payments?
      all << ["organisation", st("suggestions.not_https")] if organisation.website&.start_with?("http://")
      all << ["organisation", st("suggestions.no_back_office")] if organisation.back_office_emails.empty?
      all << ["emails", st("suggestions.layout_content", name: SetupEmails.layout.name)] unless SetupEmails.layout_shows_pages?
      all << ["emails", st("suggestions.layout_signals", name: SetupEmails.layout.name)] unless SetupEmails.layout_shows_messages?
      all << ["emails", st("suggestions.no_welcome")] unless RadiantReader::Message.functional("welcome")
      all
    end

    def ready? = problems.values.all?(&:empty?)

    def status(step)
      return self.class.open? ? :opened : (ready? ? :ready : :waiting) if step == "open"
      return :to_do if problems[step].any?

      OPTIONAL.include?(step) ? :optional : :done
    end

    # What a new member would pay for a full year: the first level, and the
    # first group they could choose. nil until the prices work.
    def example
      calculator = Pricing.new(organisation).calculator
      group = calculator_groups&.offered&.first&.group_id
      choice = organisation.main_group? ? { main_group: group } : { groups: [group].compact }
      year = Date.current.year + 1
      calculator.quote(term: Term.new(begins_on: Date.new(year, 1, 1), expires_on: Date.new(year, 12, 31)),
                       level: LevelRecord.ordered.find_by(kind: "level", active: true)&.key, **choice)
    rescue Error, ArgumentError, TypeError
      nil
    end

    private

    def st(key, **) = I18n.t("radiant_membership_manager.admin.setup.#{key}", **)

    def calculator_groups = Pricing.new(organisation).subscription_groups

    def settings_problems
      Organisation.errors(Settings.values).map { |key, message| [step_for(key), "#{I18n.t("config.#{key}")} #{message}"] }
    end

    def step_for(key)
      KEYS.find { |_, keys| keys.include?(key) }&.first ||
        SECTION_STEPS.fetch(Settings::SECTIONS.find { |_, keys| keys.include?(key) }&.first, "organisation")
    end

    # The levels, magazine and levies together, as the subscription form
    # would find them.
    def price_problems
      Pricing.new(organisation).calculator
      []
    rescue Levels::Invalid => e
      e.errors.map { |key, message| "#{price_name(key)} #{message}" }
    rescue Error, ArgumentError, TypeError => e
      [e.message]
    end

    def price_name(key)
      return st("problems.levels") if key.to_s == "levels"

      key.is_a?(Integer) ? RadiantReader::Group.find_by(id: key)&.name || key : LevelRecord.find_by(key:)&.name.presence || key
    end

    def provider_missing? = !organisation.payment_provider.nil? && !OnlinePayments.providers.key?(organisation.payment_provider)
  end
end
