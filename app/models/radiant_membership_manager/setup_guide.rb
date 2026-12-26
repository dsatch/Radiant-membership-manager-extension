module RadiantMembershipManager
  # The guided setup (Readers → Setup; Dean, 26 December 2026): one question
  # at a time, where each answer decides what's asked next. Nothing is made
  # or changed until the list at the end is agreed to (create!).
  #
  # The answers start from what the site has, so one that's already set up
  # can add to it. It never renames or removes what's there, or changes any
  # price but those of the charges added to every membership, and an answer
  # that's left as it was changes nothing.
  #
  # Two of its parts are built: the organisation, joining and levels, and
  # then groups (SetupGuideGroups). The steps (SetupWizard) do the rest.
  class SetupGuide
    # Each question, in order, and the part it's in.
    QUESTIONS = { "organisation" => "about", "contact" => "about", "charge" => "joining", "approval" => "joining",
                  "kinds" => "levels", "levels" => "levels", "extra" => "levels", "groups" => "groups", "pages" => "groups", "check" => "check" }.freeze
    PARTS = QUESTIONS.values.uniq.freeze

    # The answers each question's form gives.
    FIELDS = { "organisation" => %w[name short_name],
               "contact" => %w[website contact_email sender_email reply_to_email back_office_emails postal_address phone logo_url],
               "charge" => %w[charge], "approval" => %w[approval rules_path], "kinds" => %w[kinds], "levels" => %w[rows],
               "extra" => %w[extra extra_name extra_price extra_code extra_there], "groups" => %w[has_groups], "pages" => %w[publish members_home], "check" => [] }.freeze
    ROW = %w[name description price code].freeze
    MOST = 30

    # The answers that are settings as they stand.
    SETTINGS = (FIELDS["organisation"] + FIELDS["contact"] + %w[rules_path]).to_h { [_1, "membership.#{_1}"] }.freeze

    CHARGES = %w[free website invoice].freeze
    # Without Xero a level's account code goes nowhere, but it must have one.
    NO_CODE = "-".freeze

    def initialize = @saved = SetupAnswers.current

    # The part a question is in, or nil if there's no such question.
    def self.part(question) = QUESTIONS[question] || (SetupGuideGroups.split(question) && "groups")

    def groups = @groups ||= SetupGuideGroups.new(self)

    def answers = @answers ||= site.merge(@saved.answers)
    def [](key) = answers[key]
    def started? = @saved.persisted?

    # Keeps what was typed for a question, whether or not it will do.
    def save(question, posted)
      given = if SetupGuideGroups.split(question) then { "group_kinds" => groups.merge(question, posted) }
              else
                FIELDS.fetch(question).to_h do |key|
                  value = posted[key]
                  [key, case key
                        when "rows" then rows_from(value)
                        when "extra_there" then charged.to_h { |charge| [charge.key, value.respond_to?(:[]) ? value[charge.key].to_s.strip : ""] }
                        else value.to_s.gsub("\r\n", "\n").strip
                        end]
                end
              end
      @saved.update!(answers: @saved.answers.merge(given))
      @answers = @problems = @groups = nil
    end

    def forget! = SetupAnswers.destroy_all

    # The questions the answers so far call for.
    def questions
      asked = QUESTIONS.keys.select do |question|
        case question
        when "levels" then several? || offered.empty?
        when "extra" then paid?
        when "pages" then groups.pages_to_make.any?
        else true
        end
      end
      asked.insert(asked.index("groups") + 1, *groups.questions)
    end

    def problems(question) = (@problems ||= {})[question] ||= problems_with(question)

    # The first question still to be answered, or the check.
    def next_to_do = questions.find { problems(_1).any? } || "check"
    def reached?(question) = questions.include?(question) && questions.index(question) <= questions.index(next_to_do)
    def after(question) = questions[questions.index(question) + 1]
    def before(question) = questions[questions.index(question) - 1]

    def paid? = !self["charge"].blank? && self["charge"] != "free"
    def several? = self["kinds"] == "several"
    def extra? = paid? && self["extra"] == "yes"
    def asks_codes? = XeroApi.configured?

    # The levels the site has on offer already.
    def offered = @offered ||= LevelRecord.ordered.where(kind: "level", active: true).to_a

    # What's added to every membership already.
    def charged = @charged ||= LevelRecord.ordered.where(kind: "add_on", active: true, required: true).to_a

    # What's typed as one of those charges' price, or the price it has.
    def charge_price(charge) = (self["extra_there"] || {}).fetch(charge.key) { format("%.2f", charge.annual_price) }

    # The charges whose price would change, as [charge, price].
    def new_charge_prices
      return [] unless paid?

      charged.map { [_1, price(charge_price(_1))] }.select { |charge, amount| amount && amount != charge.annual_price }
    end

    # The new levels: as many boxes as they need, at least.
    def rows
      return [] if !several? && offered.any?

      typed = Array(self["rows"])
      typed = typed.first(1) unless several?
      typed + Array.new([fewest - typed.size, 0].max) { {} }
    end

    def fewest = [(several? ? 2 : 1) - offered.size, 0].max

    # The settings that would change, as key => value.
    def settings
      new = SETTINGS.to_h { |answer, key| [key, self[answer].to_s] }
      new["membership.sender_email"] = self["contact_email"] if self["sender_email"].blank?
      new["membership.back_office_emails"] = self["contact_email"] if self["back_office_emails"].blank? && site["contact_email"].blank?
      new["membership.take_payments?"] = (self["charge"] == "website").to_s if changed?("charge")
      new["membership.new_members_need_approval?"] = (self["approval"] == "yes").to_s if changed?("approval")
      new["membership.features.levels?"] = several?.to_s if changed?("kinds")
      new.merge(groups.settings).reject { |key, value| value == ::Radiant::Config[key].to_s }
    end

    # The levels, and the extra charge, that would be made.
    def new_levels
      @taken = LevelRecord.pluck(:key)
      position = LevelRecord.maximum(:position).to_i
      made = rows.map { |row| level(row, position += 1) }
      made << level({ "name" => self["extra_name"], "price" => self["extra_price"], "code" => self["extra_code"] }, position + 1, kind: "add_on", required: true) if extra?
      made
    end

    # What someone joining would pay for a full year, as [name, amount, which]:
    # the first level, and what's added to every membership. Which are the new
    # ones ("level" and "extra") lets the page follow them as they're typed.
    def example
      return [] unless paid?

      first = offered.first&.then { [_1.name, _1.annual_price] } || rows.first&.then { [_1["name"], price(_1["price"]), "level"] }
      extras = charged.map { [_1.name, price(charge_price(_1)), "there-#{_1.id}"] }
      extras << [self["extra_name"], price(self["extra_price"]), "extra"] if extra?
      [first, *extras, groups.example_levy].compact.select { |name, amount| name.present? && amount }
    end

    # They've said people pay, but what's there now is free, and stays so.
    def still_free? = paid? && changed?("charge") && offered.any? && offered.all? { _1.annual_price.to_d.zero? }

    def nothing_to_do? = settings.empty? && new_levels.empty? && new_charge_prices.empty? && groups.special_rows.empty? && groups.kinds.empty?

    # Makes it all, or none of it. Gives what went wrong, as sentences, and
    # made says what was made.
    attr_reader :made

    def create!
      failed = []
      ActiveRecord::Base.transaction do
        SetupWizard.keep_closed!
        # The groups come first, as settings name them.
        levels = new_levels
        repriced = new_charge_prices
        changes = settings.keys
        groups_made = groups.create!(publish: self["publish"] == "yes")
        settings.slice(*changes).each { |key, value| failed.concat(store(key, value)) }
        SetupWizard.fill_in_from_organisation
        levels.each(&:save!)
        repriced.each { |charge, amount| charge.update!(annual_price: amount) }
        failed.concat(Levels.errors(LevelRecord.ordered.map(&:to_rule), multiple_levels: several?).map { _1.join(" ") }) if failed.empty?
        raise ActiveRecord::Rollback if failed.any?

        @made = { levels: levels.size, groups: groups_made.groups, pages: groups_made.pages }
        forget!
      end
      failed
    rescue ActiveRecord::RecordInvalid => e
      ["#{e.record.try(:name) || e.record.try(:title)}: #{e.record.errors.full_messages.to_sentence}"]
    ensure
      # Radiant's copy of the settings isn't undone with the database.
      ::Radiant::Config.initialize_cache
    end

    # A price as typed, or nil if it isn't one.
    def price(typed)
      typed = typed.to_s.delete("$, ")
      BigDecimal(typed) if typed.match?(/\A\d+(\.\d{1,2})?\z/)
    end

    # The pages whose title or address has the words, as [address, titles].
    def self.pages(words)
      words = words.to_s.strip
      return [] if words.length < 2

      like = "%#{::Page.sanitize_sql_like(words.downcase.delete_suffix('/').split('/').last.to_s)}%"
      found = ::Page.where("LOWER(title) LIKE :like OR LOWER(slug) LIKE :like", like:).order(Arel.sql("LENGTH(title)"), :id).limit(12)
      found.reject { _1.is_a?(::FileNotFoundPage) }.map { |page| [page.path, [page, *page.ancestors].reverse.drop(1).map(&:title).join(" › ").presence || page.title] }
    end

    private

    def gt(key, **) = I18n.t("radiant_membership_manager.admin.setup_guide.#{key}", **)

    # What the site has now. On a new one, the choices haven't been made.
    def site
      @site ||= begin
        organisation = RadiantMembershipManager.organisation
        there = LevelRecord.exists?(active: true)
        charge = if !there then nil
                 elsif LevelRecord.where(active: true).all? { _1.annual_price.to_d.zero? } then "free"
                 else organisation.take_payments? ? "website" : "invoice"
                 end
        SETTINGS.transform_values { ::Radiant::Config[_1].to_s.gsub("\r\n", "\n") }.merge(
          "charge" => charge, "approval" => (organisation.approval? ? "yes" : "no" if there),
          "kinds" => (organisation.levels? ? "several" : "one" if there), "rows" => [], "extra" => ("no" if there), "publish" => "no", "members_home" => "public",
          "has_groups" => ("no" if groups_there?), "group_kinds" => []
        )
      end
    end

    def problems_with(question)
      return [] if question == "check"

      SetupGuideGroups.split(question) ? groups.problems(question) : send(:"#{question}_problems")
    end

    def groups_problems = %w[yes no].include?(self["has_groups"]) ? [] : [gt("problems.choose")]
    def pages_problems = %w[yes no].include?(self["publish"]) ? [] : [gt("problems.choose")]

    def changed?(answer) = self[answer] != site[answer]

    def groups_there? = RadiantReader::Group.exists?(id: ::Radiant::Config["membership.members_group_id"].presence)

    def rows_from(posted)
      posted = posted.respond_to?(:values) ? posted.values : Array(posted)
      posted.first(MOST).map { |row| ROW.to_h { |field| [field, row[field].to_s.strip] } }
    end

    def organisation_problems = self["name"].blank? ? [gt("problems.name")] : []

    def contact_problems
      missing = %w[website contact_email].select { self[_1].blank? }.map { gt("problems.#{_1}") }
      missing + FIELDS["contact"].filter_map { wrong(_1) }
    end

    # A setting's own check, for one that isn't as the site has it already.
    def wrong(answer)
      value = self[answer].to_s
      return if value.empty? || !changed?(answer)

      message = Organisation.send(:problem, Organisation::SETTINGS.find { _1.key == SETTINGS[answer] }.type, value)
      "#{I18n.t("config.#{SETTINGS[answer]}")} #{message}" if message
    end

    def charge_problems
      return [gt("problems.choose")] unless CHARGES.include?(self["charge"])

      self["charge"] == "free" && changed?("charge") && offered.any? { _1.annual_price.to_d.positive? } ? [gt("problems.has_prices")] : []
    end

    def approval_problems
      return [gt("problems.choose")] unless %w[yes no].include?(self["approval"])
      return [] if self["rules_path"].blank? || !changed?("rules_path")

      [wrong("rules_path") || (gt("problems.no_page", path: self["rules_path"]) unless published_page?(self["rules_path"]))].compact
    end

    def published_page?(path)
      page = ::Page.find_by_path(path, false)
      !page.nil? && !page.is_a?(::FileNotFoundPage) && page.published?
    rescue ::Page::MissingRootPageError
      false
    end

    def kinds_problems
      return [gt("problems.choose")] unless %w[one several].include?(self["kinds"])

      !several? && offered.many? ? [gt("problems.has_levels", count: offered.size)] : []
    end

    def levels_problems
      names = rows.map { _1["name"].to_s }
      return [gt("problems.level_names")] if names.any?(&:blank?)

      there = LevelRecord.pluck(:name).map(&:downcase)
      found = names.uniq(&:downcase).filter_map do |name|
        if there.include?(name.downcase) then gt("problems.level_there", name:)
        elsif names.many? { _1.casecmp?(name) } then gt("problems.level_twice", name:)
        end
      end
      found << gt("problems.level_prices") if paid? && rows.any? { price(_1["price"]).nil? }
      found << gt("problems.codes") if paid? && asks_codes? && rows.any? { _1["code"].blank? }
      found
    end

    def extra_problems
      return [gt("problems.choose")] unless %w[yes no].include?(self["extra"])

      found = charged.reject { price(charge_price(_1)) }.map { gt("problems.charge_price", name: _1.name) }
      return found unless extra?

      found << gt("problems.extra_name") if self["extra_name"].blank?
      name = self["extra_name"].to_s
      if charged.any? { _1.name.casecmp?(name) } then found << gt("problems.charge_there", name:)
      elsif LevelRecord.pluck(:name).any? { _1.casecmp?(name) } then found << gt("problems.level_there", name:)
      elsif name.present? && rows.any? { _1["name"].to_s.casecmp?(name) } then found << gt("problems.level_twice", name:)
      end
      found << gt("problems.extra_price") unless price(self["extra_price"])&.positive?
      found << gt("problems.codes") if asks_codes? && self["extra_code"].blank?
      found
    end

    def level(row, position, **others)
      code = row["code"].presence || usual&.current_account_code || NO_CODE
      LevelRecord.new(key: key_for(row["name"]), name: row["name"], description: row["description"].presence,
                      annual_price: (paid? && price(row["price"])) || 0, current_account_code: code,
                      advance_account_code: (usual.advance_account_code if usual&.current_account_code == code),
                      kind: "level", position:, active: true, **others)
    end

    # The site's first level, whose accounts new ones share.
    def usual = @usual ||= LevelRecord.ordered.where(kind: "level").first

    # Subscriptions name their level by its key, so it must be its own.
    def key_for(name)
      base = name.to_s.parameterize.presence || "level"
      key = [base, *(2..).lazy.map { "#{base}-#{_1}" }.first(@taken.size + 1)].find { !@taken.include?(_1) }
      @taken << key
      key
    end

    # Saved as the settings page would, with its checks.
    def store(key, value)
      setting = ::Radiant::Config.find_or_initialize_by(key:)
      setting.value = value
      []
    rescue ActiveRecord::RecordInvalid
      ["#{I18n.t("config.#{key}")} #{setting.errors[:value].to_sentence}"]
    rescue ::Radiant::Config::ConfigError => e
      ["#{I18n.t("config.#{key}")}: #{e.message}"]
    end
  end
end
