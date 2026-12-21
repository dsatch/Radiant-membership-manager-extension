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
        # The installed providers, when the Settings screen is shown.
        options[:select_from] = -> { OnlinePayments.providers.values.map { [_1.name, _1.key] } } if setting.type == :payment_provider
        unless %i[boolean choice payment_provider].include?(setting.type)
          options[:validate_with] = lambda do |config|
            value = config.value.to_s.strip
            message = Organisation.send(:problem, setting.type, value) unless value.empty?
            config.errors.add(:value, message) if message
          end
        end
        [setting.key, options]
      end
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
