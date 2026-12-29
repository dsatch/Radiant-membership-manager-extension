module RadiantMembershipManager
  # The levels and add-ons table and the magazine's delivery tiers table in
  # the reader settings' "Membership administration" section (Dean, 21
  # December 2026): the rows posted with the settings, checked as the
  # prices would check them (Levels.errors, Magazine.errors), with any
  # settings posted alongside, and saved to their tables.
  #
  # A row's key can't change once saved, since subscriptions name their
  # level and tier by key; a row a subscription uses can't be removed, only
  # stop being offered. A new row left blank is ignored.
  class SetupTables
    LEVEL_FIELDS = %w[key name description annual_price current_account_code advance_account_code kind required
                      waived_for_life_members position active].freeze
    TIER_FIELDS = %w[key name price_per_copy current_account_code advance_account_code group_id position active tax_free].freeze
    BOOLEANS = %w[required waived_for_life_members active tax_free].freeze

    # A row as posted: its record (new or saved), and whether to remove it.
    Row = Data.define(:record, :remove)

    attr_reader :levels, :tiers, :errors

    # params: the posted form (levels, tiers and config). Without levels
    # or tiers posted, that table is left as it is.
    def initialize(params)
      @posted_levels = params[:levels]
      @posted_tiers = params[:tiers]
      @organisation = Organisation.new(Organisation.defaults.merge(Settings.values).merge(posted_config(params[:config])))
      @levels = @posted_levels ? rows(LevelRecord, @posted_levels, LEVEL_FIELDS) : nil
      @tiers = @posted_tiers ? rows(MagazineTierRecord, @posted_tiers, TIER_FIELDS) : nil
      @errors = check
    end

    def save!
      [*@levels, *@tiers].each { |row| row.remove ? row.record.destroy! : row.record.save! }
    end

    private

    # Checkboxes post 1 or 0; the settings store true or false.
    def posted_config(config)
      (config.respond_to?(:to_unsafe_h) ? config.to_unsafe_h : config.to_h).to_h do |key, value|
        definition = ::Radiant::Config.definitions[key]
        [key, definition&.boolean? ? (%w[1 true].include?(value.to_s) ? "true" : "false") : value]
      end
    end

    def rows(model, posted, fields)
      posted.to_unsafe_h.filter_map do |id, values|
        values = values.slice(*fields, "remove")
        if id.to_s.start_with?("new")
          # A price of 0 on its own is the table's default, not a new row.
          entered = values.except("kind", "remove", *BOOLEANS, "position").values.map { _1.to_s.strip }
          next if entered.all? { _1.empty? || _1.match?(/\A0+(\.0*)?\z/) }

          record = model.new
        else
          record = model.find(id)
          values = values.except("key")
        end
        attributes = values.except("remove").to_h do |field, value|
          [field, BOOLEANS.include?(field) ? value.to_s == "1" : value.to_s.strip.presence]
        end
        attributes["position"] = attributes["position"].to_i
        BOOLEANS.each { |field| attributes[field] = false if fields.include?(field) && !values.key?(field) }
        record.assign_attributes(attributes)
        Row.new(record:, remove: values["remove"].to_s == "1")
      end
    end

    def check
      problems = []
      if @levels
        kept = @levels.reject(&:remove).map(&:record)
        problems += Levels.errors(kept.map { rule(_1) }, multiple_levels: @organisation.levels?)
        problems += in_use(@levels) do |key|
          Subscription.where(level: key).or(Subscription.where(add_ons: add_ons_with(key)))
        end
      end
      if @tiers
        kept = @tiers.reject(&:remove).map { rule(_1.record) }
        problems += if (settings = @organisation.magazine_settings)
                      Magazine.errors(**settings, tiers: kept)
                    else
                      # Without the magazine, only each row's key and name.
                      Magazine.errors(name: "magazine", tiers: kept, member_price: 0, member_account_codes: { current: "-" })
                              .reject { _1.first == "magazine" }
                    end
        problems += in_use(@tiers) { |key| Subscription.where(magazine_tier: key) }
      end
      problems
    end

    # A row's rule, or a stand-in when the row can't be one (a missing
    # price), so the checks report it rather than fail.
    def rule(record)
      record.to_rule
    rescue ArgumentError, TypeError
      record.class.new(record.attributes.merge("position" => 0)).to_rule
    end

    # The lists of add-ons, as saved, that have this one. Compared here, since
    # databases differ in how they join text.
    def add_ons_with(key)
      Subscription.unscoped.distinct.pluck(:add_ons).select { _1.to_s.split.include?(key) }
    end

    def in_use(rows)
      rows.select { _1.remove && _1.record.persisted? }.filter_map do |row|
        count = yield(row.record.key).count
        [row.record.key, "is used by #{count} #{count == 1 ? 'subscription' : 'subscriptions'}; untick Offered instead"] if count.positive?
      end
    end
  end
end
