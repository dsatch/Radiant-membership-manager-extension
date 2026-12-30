module RadiantMembershipManager
  # The guided setup (Readers → Setup; Dean, 26 December 2026): one question
  # at a time, where each answer decides what's asked next. Nothing is made
  # or changed until the list at the end is agreed to (create!).
  #
  # The answers start from what the site has, its levels and groups
  # included, so one that's already set up can change them or add to them
  # (Dean, 27 December 2026). It never removes any, and an answer that's left
  # as it was changes nothing. For what's there, only what's been changed is
  # kept, so a change made elsewhere in the meantime isn't undone.
  #
  # The organisation, joining and levels are here, groups in
  # SetupGuideGroups, and the rest in SetupGuideDetails. The
  # Setup page then says what's missing, and opens registration
  # (SetupChecks).
  class SetupGuide
    # Each question, in order, and the part it's in.
    QUESTIONS = { "organisation" => "about", "contact" => "about", "charge" => "joining", "approval" => "joining",
                  "numbers" => "joining", "address" => "joining", "kinds" => "levels", "levels" => "levels", "extra" => "levels", "groups" => "groups", "pages" => "groups", **SetupGuideDetails::QUESTIONS, "check" => "check" }.freeze
    PARTS = QUESTIONS.values.uniq.freeze

    # The answers each question's form gives.
    FIELDS = { "organisation" => %w[name short_name],
               "contact" => %w[website contact_email sender_email reply_to_email back_office_emails postal_address phone logo_url],
               "charge" => %w[charge], "approval" => %w[approval rules_path], "numbers" => %w[numbers], "address" => %w[address], "kinds" => %w[kinds], "levels" => %w[rows],
               "extra" => %w[extra extra_name extra_price extra_code extra_there], "groups" => %w[has_groups], "pages" => %w[publish members_home], "check" => [] }.freeze
    ROW = %w[name description price code].freeze
    MOST = 30

    # The answers that are settings as they stand.
    SETTINGS = (FIELDS["organisation"] + FIELDS["contact"] + %w[rules_path]).to_h { [_1, "membership.#{_1}"] }.freeze

    # Who has to give a postal address (membership.address_needed).
    ADDRESSES = %w[always magazine never].freeze
    CHARGES = %w[free website invoice].freeze
    # Without an accounting system a level's account code goes nowhere, but it must have one.
    NO_CODE = "-".freeze

    def initialize = @saved = SetupAnswers.current

    # The part a question is in, or nil if there's no such question.
    def self.part(question) = QUESTIONS[question] || (SetupGuideGroups.split(question) && "groups")

    def groups = @groups ||= SetupGuideGroups.new(self)
    def details = @details ||= SetupGuideDetails.new(self)

    def answers = @answers ||= site.merge(@saved.answers)
    def [](key) = answers[key]
    def started? = @saved.persisted?

    # Keeps what was typed for a question, whether or not it will do.
    def save(question, posted)
      return if question == "groups" && groups.there?

      given = if SetupGuideGroups.split(question) then { "group_kinds" => groups.merge(question, posted) }
              elsif SetupGuideDetails::QUESTIONS.key?(question) then details.given(question, posted)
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
      @answers = @problems = @groups = @details = nil
    end

    def forget! = SetupAnswers.destroy_all

    # Another kind of group, and one that isn't wanted after all.
    def add_kind! = keep_kinds(groups.with_another)
    def drop_kind!(i) = keep_kinds(groups.without(i))

    # The questions the answers so far call for.
    def questions
      asked = QUESTIONS.keys.select do |question|
        case question
        when "extra" then paid?
        when "pages" then groups.pages_to_make.any?
        when *SetupGuideDetails::QUESTIONS.keys then details.asked?(question)
        else true
        end
      end
      asked.insert(asked.index("groups") + 1, *groups.questions)
    end

    def problems(question) = (@problems ||= {})[question] ||= problems_with(question)

    # The first question still to be answered, or the check.
    def next_to_do = questions.find { problems(_1).any? } || "check"
    def reached?(question) = questions.include?(question) && questions.index(question) <= questions.index(next_to_do)

    # The parts that can be gone to, as [part, its first question, whether
    # it's done]. The check isn't one.
    def parts
      questions.group_by { SetupGuide.part(_1) }.except("check").filter_map do |part, inside|
        [part, inside.first, inside.all? { reached?(_1) && problems(_1).empty? }] if reached?(inside.first)
      end
    end

    # Where the site has groups, the list of them is where each kind's
    # questions start and end.
    def after(question)
      return questions[questions.index(question) + 1] unless groups.there?
      return groups.questions.find { problems(_1).any? } || after_groups if question == "groups"

      groups.ends?(question) ? "groups" : questions[questions.index(question) + 1]
    end

    def before(question)
      return "groups" if groups.there? && (groups.starts?(question) || question == after_groups)

      questions[questions.index(question) - 1]
    end

    def paid? = !self["charge"].blank? && self["charge"] != "free"
    def several? = self["kinds"] == "several"
    def extra? = paid? && self["extra"] == "yes"
    def asks_codes? = Accounting.current.ready?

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

    # The levels, as rows: those on offer, with any changes, then new ones, with
    # as many boxes as they need at least.
    def rows
      there = offered.map { |level| level_row(level).merge(typed_level(level.key) || {}) }
      typed = Array(self["rows"]).reject { _1["key"].present? }
      typed = typed.first([1 - there.size, 0].max) unless several?
      there + typed + Array.new([(several? ? 2 : 1) - there.size - typed.size, 0].max) { {} }
    end

    def new_rows = rows.reject { _1["key"].present? }
    def fewest = [several? ? 2 : 1, offered.size].max

    # The levels that would change, as [level, its new attributes].
    def changed_levels
      offered.zip(rows).filter_map do |level, row|
        new = { name: row["name"], description: row["description"].presence }
        new[:annual_price] = price(row["price"]) if paid? && price(row["price"])
        new[:current_account_code] = row["code"] if paid? && asks_codes? && row["code"].present?
        new = new.reject { |field, value| value == level[field].presence }
        [level, new] if new.any?
      end
    end

    # The settings that would change, as key => value.
    def settings
      new = SETTINGS.to_h { |answer, key| [key, self[answer].to_s] }
      new["membership.sender_email"] = self["contact_email"] if self["sender_email"].blank?
      new["membership.back_office_emails"] = self["contact_email"] if self["back_office_emails"].blank? && site["contact_email"].blank?
      new["membership.take_payments?"] = (self["charge"] == "website").to_s if changed?("charge")
      new["membership.new_members_need_approval?"] = (self["approval"] == "yes").to_s if changed?("approval")
      new["membership.own_member_numbers?"] = (self["numbers"] == "yes").to_s if changed?("numbers")
      new["membership.address_needed"] = self["address"].to_s if changed?("address")
      new["membership.features.levels?"] = several?.to_s if changed?("kinds")
      new.merge(groups.settings, details.settings).reject { |key, value| value == ::Radiant::Config[key].to_s }
    end

    # The levels, and the extra charge, that would be made.
    def new_levels
      @taken = LevelRecord.pluck(:key)
      position = LevelRecord.maximum(:position).to_i
      made = new_rows.map { |row| level(row, position += 1) }
      made << level({ "name" => self["extra_name"], "price" => self["extra_price"], "code" => self["extra_code"] }, position + 1, kind: "add_on", required: true) if extra?
      made
    end

    # What someone joining would pay for a full year, as [name, amount, which]:
    # the first level, and what's added to every membership. Which each is
    # ("level" and "extra") lets the page follow it as it's typed.
    def example
      return [] unless paid?

      first = rows.first&.then { [_1["name"], price(_1["price"]), "level"] }
      extras = charged.map { [_1.name, price(charge_price(_1)), "there-#{_1.id}"] }
      extras << [self["extra_name"], price(self["extra_price"]), "extra"] if extra?
      [first, *extras, details.example, groups.example_levy].compact.select { |name, amount| name.present? && amount }
    end

    # They've said people pay, but what's there now is free, and stays so.
    def still_free? = paid? && changed?("charge") && offered.any? && rows.all? { price(_1["price"]).to_d.zero? }

    def nothing_to_do? = settings.empty? && new_levels.empty? && new_charge_prices.empty? && changed_levels.empty? && groups.nothing_to_do? && details.nothing_to_do?

    # Makes it all, or none of it. Gives what went wrong, as sentences, and
    # made says what was made.
    attr_reader :made

    def create!
      failed = []
      ActiveRecord::Base.transaction do
        SetupChecks.keep_closed!
        before = SetupChecks.from_organisation
        # The groups come first, as settings name them.
        levels = new_levels
        repriced = new_charge_prices
        relevelled = changed_levels
        changes = settings.keys
        groups_made = groups.create!(publish: self["publish"] == "yes")
        details_made = details.create!
        settings.slice(*changes).each { |key, value| failed.concat(store(key, value)) }
        SetupChecks.fill_in_from_organisation(before)
        failed.concat(details.errors)
        levels.each(&:save!)
        repriced.each { |charge, amount| charge.update!(annual_price: amount) }
        relevelled.each { |level, new| level.update!(new) }
        failed.concat(Levels.errors(LevelRecord.ordered.map(&:to_rule), multiple_levels: several?).map { _1.join(" ") }) if failed.empty?
        raise ActiveRecord::Rollback if failed.any?

        @made = { levels: levels.size, groups: groups_made.groups + details_made.groups, tiers: details_made.tiers, emails: details_made.emails, pages: groups_made.pages,
                  changed: groups_made.changed + details_made.changed + repriced.size + relevelled.size }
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
          "numbers" => (organisation.own_member_numbers? ? "yes" : "no" if there), "address" => (organisation[:address_needed] if there),
          "kinds" => (organisation.levels? ? "several" : "one" if there), "rows" => [], "extra" => ("no" if there), "publish" => "no", "members_home" => "public",
          "has_groups" => (groups.there? ? "yes" : "no" if groups_there?), "group_kinds" => [], **details.site
        )
      end
    end

    def problems_with(question)
      return [] if question == "check"

      return details.problems(question) if SetupGuideDetails::QUESTIONS.key?(question)

      SetupGuideGroups.split(question) ? groups.problems(question) : send(:"#{question}_problems")
    end

    def groups_problems = groups.there? || %w[yes no].include?(self["has_groups"]) ? [] : [gt("problems.choose")]
    def numbers_problems = %w[yes no].include?(self["numbers"]) ? [] : [gt("problems.choose")]
    def address_problems = ADDRESSES.include?(self["address"]) ? [] : [gt("problems.choose")]
    def pages_problems = %w[yes no].include?(self["publish"]) ? [] : [gt("problems.choose")]

    def keep_kinds(kinds)
      @saved.update!(answers: @saved.answers.merge("group_kinds" => kinds))
      @answers = @problems = @groups = @details = nil
    end

    # The first question that isn't about groups.
    def after_groups = questions[questions.index(groups.questions.last) + 1]

    def changed?(answer) = self[answer] != site[answer]

    def groups_there? = RadiantReader::Group.exists?(id: ::Radiant::Config["membership.members_group_id"].presence)

    # A level that's there keeps only what's changed.
    def rows_from(posted)
      posted = posted.respond_to?(:values) ? posted.values : Array(posted)
      posted.first(MOST + offered.size).filter_map do |row|
        given = ROW.select { row.key?(_1) }.to_h { |field| [field, row[field].to_s.strip] }
        next ROW.to_h { [_1, ""] }.merge(given) if row["key"].blank?

        level = offered.find { _1.key == row["key"].to_s } or next
        there = level_row(level)
        changed = (typed_level(level.key) || {}).merge(given).reject { |field, value| same_value?(field, value, there[field]) }
        changed.merge("key" => level.key)
      end
    end

    def level_row(level)
      { "key" => level.key, "name" => level.name.to_s, "description" => level.description.to_s,
        "price" => format("%.2f", level.annual_price), "code" => level.current_account_code.to_s }
    end

    def typed_level(key) = Array(self["rows"]).find { _1["key"] == key }
    def same_value?(field, value, there) = value == there || (field == "price" && price(value) && price(value) == price(there))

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

      there = LevelRecord.where.not(id: offered.map(&:id)).pluck(:name).map(&:downcase)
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
      elsif LevelRecord.where.not(id: offered.map(&:id)).pluck(:name).any? { _1.casecmp?(name) } then found << gt("problems.level_there", name:)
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
                      kind: "level", position:, active: true, waived_for_life_members: true, **others)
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
