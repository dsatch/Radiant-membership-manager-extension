module RadiantMembershipManager
  # The membership.* settings in Radiant: each of Organisation::SETTINGS as
  # a Radiant setting definition, so the Settings screen describes it, shows
  # checkboxes and menus, and refuses a value Organisation would reject.
  #
  # As the reader does (Dean, 19 Dec 2026): register adds the definitions
  # when the site starts, and a migration stores each default a site
  # doesn't have yet (store_defaults), since the database may not exist
  # when the site starts.
  module Settings
    module_function

    # The definitions, by key. A setting the organisation must give (such as
    # its name) can't be saved blank, except an on/off one, since off is
    # false, which Rails counts as blank; one with a list of choices is a
    # menu.
    def definitions
      Organisation::SETTINGS.to_h do |setting|
        options = { notes: setting.description, default: setting.default, definer: "radiant_membership_manager" }
        options[:allow_blank] = false if setting.required && setting.type != :boolean
        options[:type] = :boolean if setting.type == :boolean
        options[:select_from] = Organisation::MAGAZINE_PRICING if setting.type == :choice
        options[:select_from] = -> { named_choices(setting) } if %i[address_needed magazine_format].include?(setting.type)
        # The installed providers, when the Settings screen is shown.
        options[:select_from] = -> { OnlinePayments.providers.values.map { [_1.name, _1.key] } } if setting.type == :payment_provider
        unless [:boolean, :payment_provider, *Organisation::CHOICES.keys].include?(setting.type)
          options[:validate_with] = lambda do |config|
            value = config.value.to_s.strip
            message = Organisation.send(:problem, setting.type, value) unless value.empty?
            config.errors.add(:value, message) if message
          end
        end
        [setting.key, options]
      end
    end

    # A menu's choices in words, as [words, value].
    def named_choices(setting) = Organisation::CHOICES.fetch(setting.type).map { [choice_name(setting.key, _1), _1] }

    # A setting's value in words, if it has any.
    def choice_name(key, value)
      return value unless Organisation::SETTINGS.any? { _1.key == key && Organisation::CHOICES.key?(_1.type) }

      I18n.t(value, scope: [:radiant_membership_manager, :admin, :settings, :choices, key.split(".").last], default: value)
    end

    # Adds the definitions, leaving any another extension made first, as
    # Radiant's own definitions are added.
    def register(registry = ::Radiant::Config.definitions)
      definitions.each do |key, options|
        next if registry[key] && !registry[key].empty?

        registry[key] = ::Radiant::Config::Definition.new(options)
      end
    end

    # The defaults as the config table stores them.
    def defaults = Organisation.defaults.compact

    # Stores each default whose setting the site doesn't have. A setting
    # the site has, even blank, is left alone. Gives the keys stored.
    def store_defaults(table = ConfigRow)
      have = table.where(key: defaults.keys).pluck(:key)
      (defaults.keys - have).each { |key| table.create!(key:, value: defaults[key]) }
    end

    # The "Membership administration" section of the reader's settings
    # page: the settings in fieldsets (Dean, 21 December 2026).
    SECTIONS = {
      organisation: %w[membership.name membership.short_name membership.website membership.contact_email membership.sender_email
                       membership.reply_to_email membership.back_office_emails membership.postal_address membership.phone
                       membership.fax membership.logo_url membership.own_member_numbers? membership.member_id_label
                       membership.placeholder_email_domain],
      features: %w[membership.features.levels? membership.features.main_group? membership.features.magazine?
                   membership.features.donations? membership.features.subscription_on_details?
                   membership.features.group_friends?],
      joining: %w[membership.take_payments? membership.new_members_need_approval? membership.address_needed membership.after_signup_path membership.rules_path
                  membership.help_path membership.subscription_form_path],
      prices: %w[membership.currency membership.financial_year_end membership.tax_name membership.tax_label membership.tax_number],
      groups: %w[membership.secretary_group_id membership.roles_group_id membership.members_group_id membership.newsletter_group_id
                 membership.non_members_group_id membership.past_members_group_id membership.non_renewed_members_group_id
                 membership.resigned_group_id membership.group_roles membership.group_lists membership.main_group_label],
      magazine: %w[membership.magazine.name membership.magazine.format membership.magazine_group_id membership.magazine.member_pricing membership.magazine.member_price
                   membership.magazine.member_account_code membership.magazine.member_advance_account_code
                   membership.magazine.without_membership?],
      donations: %w[membership.donations.fund_name membership.donations.account_code membership.donations.signatory
                    membership.donations.signature_url membership.charity_statement],
      payments_and_printing: %w[membership.payment_provider membership.surcharge_percent membership.surcharge_account_code
                                membership.bank_account membership.direct_credit_note],
      accounts: %w[membership.subscription_groups.tracking_category],
      reports: %w[membership.reports.group_columns membership.reports.newsletter_group_id
                  membership.reports.newsletter_target_group_ids]
    }.freeze

    # The sections shown: the accounts' only with an accounting extension,
    # whose own settings it has too (Accounting).
    def sections = Accounting.installed? ? SECTIONS : SECTIONS.except(:accounts)

    # Shown by the marketplace extension with its own settings, since
    # there's nothing to link to without it (Dean, 26 December 2026).
    MARKETPLACE_KEYS = %w[membership.marketplace_listing_path].freeze

    # Settings edited in a box of several lines, one item per line.
    MULTILINE = %i[multiline group_columns group_roles group_lists].freeze

    # Other gems' settings the organisation reads by name, without
    # depending on those gems (Organisation#marketplace_group_ids).
    OTHER_KEYS = %w[marketplace.member_group_ids].freeze

    # The membership.* settings as Radiant holds them, with their defaults,
    # and the other gems' settings the organisation reads.
    def values
      keys = Organisation::SETTINGS.map(&:key) + OTHER_KEYS
      Organisation.defaults.merge(keys.to_h { [_1, ::Radiant::Config[_1]] }.compact)
    end

    # The config table, without Radiant::Config's validation and cache.
    class ConfigRow < ::ActiveRecord::Base
      self.table_name = "config"
    end
  end
end
