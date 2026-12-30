module RadiantMembershipManager
  # The guided setup's third part (SetupGuide; Dean, 27 December 2026):
  # newsletters, the emails people are sent, the magazine, how people pay,
  # tax, the accounts, donations, and the layout of members' pages.
  #
  # As with the rest, the answers start from what the site has. Turning
  # something off clears its setting, and never removes a group, a delivery
  # area or an email.
  class SetupGuideDetails
    QUESTIONS = { "newsletter" => "touch", "emails" => "touch", "magazine" => "touch", "tiers" => "touch", "paying" => "paying", "tax" => "paying", "accounts" => "paying",
                  "donations" => "paying", "layout" => "looks" }.freeze
    FIELDS = { "newsletter" => %w[has_newsletter newsletter_name],
               "magazine" => %w[has_magazine magazine_name magazine_format magazine_pricing magazine_price magazine_code magazine_alone],
               "paying" => %w[pay_by bank_account payment_provider surcharge_percent surcharge_code],
               "tax" => %w[taxed tax_name tax_number currency], "accounts" => %w[financial_year_end],
               "donations" => %w[has_donations fund_name fund_code signatory charity_statement], "layout" => %w[layout] }.freeze
    # The settings each question's answers go to, for the list at the end.
    KEYS = { "magazine" => %w[features.magazine? magazine.name magazine.format magazine.member_pricing magazine.member_price magazine.member_account_code magazine.without_membership?],
             "paying" => %w[bank_account payment_provider surcharge_percent surcharge_account_code],
             "tax" => %w[tax_name tax_label tax_number currency], "accounts" => %w[financial_year_end],
             "donations" => %w[features.donations? donations.fund_name donations.account_code donations.signatory charity_statement] }
           .transform_values { |keys| keys.map { "membership.#{_1}" } }.merge("layout" => %w[reader.layout]).freeze
    TIER_ROW = %w[name price code].freeze
    PRICING = %w[flat tier optional].freeze
    MOST = 30

    # A group with a job: its setting, the one that has it, its name, and
    # another of that name that's there to be used.
    Job = Data.define(:kind, :group, :name, :there) do
      def new? = group.nil? && there.nil?
      def renamed? = !group.nil? && group.name != name
    end

    Made = Data.define(:groups, :emails, :tiers, :changed)

    # Those lists with what the accounting extension adds (Accounting).
    def self.fields(question) = FIELDS.fetch(question) + (question == "accounts" ? Accounting.current.setup_fields.keys : [])
    def self.keys = KEYS.merge("accounts" => KEYS["accounts"] + Accounting.current.setup_fields.values)

    def initialize(guide) = @guide = guide

    # What the site has. The layout is the one thing here that every site
    # needs, so until it's chosen the yes or no questions are still open.
    def site
      settled = config("reader.layout").present?
      yes_no = ->(on) { on ? "yes" : ("no" if settled) }
      bank, card = config("membership.bank_account").present?, config("membership.payment_provider").present?
      { "has_newsletter" => yes_no[set_group("newsletter")], "newsletter_name" => set_group("newsletter")&.name || SetupGroups.st("groups.kinds.newsletter.default"),
        "has_magazine" => yes_no[organisation.magazine?], "magazine_name" => (organisation.magazine? ? setting("magazine.name") : ""),
        "magazine_format" => setting("magazine.format").presence || "posted",
        "magazine_pricing" => setting("magazine.member_pricing").presence || "flat", "magazine_price" => setting("magazine.member_price"),
        "magazine_code" => setting("magazine.member_account_code"), "magazine_alone" => (setting("magazine.without_membership?") == "true" ? "yes" : "no"), "tiers" => [],
        "pay_by" => (bank && card ? "both" : bank ? "bank" : card ? "card" : ("later" if settled)), "bank_account" => setting("bank_account"),
        "payment_provider" => setting("payment_provider").presence || OnlinePayments.providers.keys.first.to_s,
        "surcharge_percent" => setting("surcharge_percent").presence || "0", "surcharge_code" => setting("surcharge_account_code"),
        "taxed" => yes_no[setting("tax_number").present?], "tax_name" => setting("tax_name"), "tax_number" => setting("tax_number"), "currency" => setting("currency"),
        "financial_year_end" => setting("financial_year_end"), **accounting.setup_fields.transform_values { config(_1) },
        "has_donations" => yes_no[organisation.donations?], "fund_name" => setting("donations.fund_name"), "fund_code" => setting("donations.account_code"),
        "signatory" => setting("donations.signatory"), "charity_statement" => setting("charity_statement"),
        "layout" => config("reader.layout"), "emails" => {} }
    end

    def asked?(question)
      case question
      when "magazine", "donations" then website?
      when "tiers" then posted?
      when "paying", "tax" then @guide.paid?
      when "accounts" then @guide.paid? && @guide.asks_codes?
      when "layout" then ::Layout.exists?
      else true
      end
    end

    def given(question, posted)
      case question
      when "tiers" then { "tiers" => tiers_from(posted["tiers"]) }
      when "emails" then { "emails" => emails_from(posted["emails"]) }
      else
        typed = SetupGuideDetails.fields(question).to_h { |key| [key, posted[key].to_s.gsub("\r\n", "\n").strip] }
        # An electronic magazine isn't priced by where it goes.
        typed["magazine_pricing"] = "flat" if typed["magazine_format"] == "electronic" && typed["magazine_pricing"] == "tier"
        typed
      end
    end

    # A magazine and donations are chosen on the subscription form.
    def website? = @guide.groups.chosen_by_members?
    def magazine? = website? && @guide["has_magazine"] == "yes"
    def donations? = website? && @guide["has_donations"] == "yes"
    def electronic? = magazine? && @guide["magazine_format"] == "electronic"
    def posted? = magazine? && !electronic?
    def flat? = @guide["magazine_pricing"] == "flat"
    # Whether everyone who gets it pays the same.
    def one_price? = flat? || electronic?
    # Whether each delivery area has a price of its own.
    def tiers_priced? = !flat? || @guide["magazine_alone"] == "yes"

    # A site where people pay by invoice takes no cards.
    def pay_by
      chosen = @guide["pay_by"]
      return chosen if website?

      { "both" => "bank", "card" => "later" }.fetch(chosen, chosen)
    end

    def ways = website? && providers.any? ? %w[bank card both later] : %w[bank later]
    def bank? = @guide.paid? && %w[bank both].include?(pay_by)
    def card? = website? && %w[card both].include?(pay_by)

    # The providers installed, and the one that's set even if it isn't, as
    # [name, key].
    def providers
      installed = OnlinePayments.providers.map { |key, provider| [provider.name, key.to_s] }
      now = setting("payment_provider")
      installed + (now.present? && installed.none? { _2 == now } ? [[now, now]] : [])
    end

    # The delivery areas on offer, with any changes, then new ones.
    def offered_tiers = @offered_tiers ||= MagazineTierRecord.ordered.where(active: true).to_a

    def tiers
      typed = Array(@guide["tiers"])
      there = offered_tiers.map { |tier| tier_row(tier).merge(typed.find { _1["key"] == tier.key } || {}) }
      new = typed.reject { _1["key"].present? }
      return there + new if (there + new).any?

      Magazine.default_tiers.map { { "name" => _1.name } }
    end

    def new_tiers = posted? ? tiers.reject { _1["key"].present? } : []

    # The delivery areas that would change, as [tier, its new attributes].
    def changed_tiers
      return [] unless posted?

      offered_tiers.zip(tiers).filter_map do |tier, row|
        new = { name: row["name"] }
        new[:price_per_copy] = price(row["price"]) if tiers_priced? && price(row["price"])
        new[:current_account_code] = row["code"] if tiers_priced? && @guide.asks_codes? && row["code"].present?
        new = new.reject { |field, value| value == tier[field] }
        [tier, new] if new.any?
      end
    end

    # What every member pays for the magazine, for the price beside the page.
    def example = ([@guide["magazine_name"], price(@guide["magazine_price"])] if magazine? && flat?)

    # The groups for newsletters and for people who've only registered. Every
    # site has the second (Dean, 27 December 2026): made later, it would be
    # missing everyone who had registered by then.
    def jobs = [(job("newsletter", @guide["newsletter_name"]) if newsletter?), job("non_members", registered_name), magazine_job].compact

    # And one for whoever gets an electronic magazine, so it can be sent to
    # them, where that isn't just the members. Made when it's first set up.
    def magazine_job
      return unless electronic? && !organisation.electronic_magazine? && (!flat? || @guide["magazine_alone"] == "yes") && set_group("magazine").nil?

      job("magazine", @guide["magazine_name"])
    end

    def newsletter? = @guide["has_newsletter"] == "yes"

    # The Registered group's name, or another where that's taken.
    def registered_name
      there = set_group("non_members") and return there.name
      names = [SetupGroups.st("groups.kinds.non_members.default"), gt("check.jobs.non_members")]
      names.find { |name| !(newsletter? && name.casecmp?(@guide["newsletter_name"].to_s)) && to_be_made.none? { _1.casecmp?(name) } && !taken?(named(name), "non_members") } || names.last
    end

    # Those that would be left without their job.
    def jobs_ended = @guide["has_newsletter"] == "no" ? [set_group("newsletter")&.then { ["newsletter", _1] }].compact : []

    # The settings that would change, but for the ids of groups to be made.
    def settings
      new = jobs_ended.to_h { |kind, _| [SetupGroups.key(kind), ""] }
      add = ->(all) { all.each { |key, value| new["membership.#{key}"] = value.to_s } }
      if website?
        add["features.magazine?": magazine?] if @guide["has_magazine"].present?
        add["features.donations?": donations?] if @guide["has_donations"].present?
      end
      add[**magazine_settings] if magazine?
      add["donations.fund_name": @guide["fund_name"], "donations.account_code": code("fund_code"), "donations.signatory": @guide["signatory"], charity_statement: @guide["charity_statement"]] if donations?
      add[**payment_settings] if @guide.paid? && pay_by.present?
      add[**tax_settings] if @guide.paid? && @guide["taxed"].present?
      if asked?("accounts")
        add[financial_year_end: @guide["financial_year_end"]]
        accounting.setup_fields.each { |answer, key| new[key] = @guide[answer].to_s }
      end
      new["reader.layout"] = @guide["layout"].to_s if asked?("layout")
      new
    end

    # The emails that aren't written yet, to be changed before they're made.
    def drafts = emails.drafts
    def new_emails = drafts.reject { _1.message || (_1.subject.empty? && _1.body.empty?) }

    def nothing_to_do? = jobs.none? { _1.group.nil? || _1.renamed? } && new_tiers.empty? && changed_tiers.empty? && new_emails.empty?

    def problems(question) = send(:"#{question}_problems")

    # Makes them, in the caller's transaction, before the settings are saved.
    # Gives what was made; errors says what went wrong.
    attr_reader :errors

    def create!
      changed = changed_tiers
      renamed = jobs.select(&:renamed?)
      made = Made.new(groups: jobs.count(&:new?), emails: new_emails.size, tiers: new_tiers.size, changed: changed.size + renamed.size)
      renamed.each { |job| job.group.update!(name: job.name) }
      jobs.select { _1.group.nil? }.each { |job| ::Radiant::Config[SetupGroups.key(job.kind)] = (job.there || RadiantReader::Group.create!(name: job.name)).id.to_s }
      make_tiers!
      changed.each { |tier, new| tier.update!(new) }
      writing = emails
      @errors = writing.save ? [] : writing.errors
      made
    end

    # A layout's name, and what it seems to be missing.
    def layouts
      ::Layout.order(:name).map do |layout|
        missing = [("content" unless SetupEmails.layout_shows_pages?(layout)), ("signals" unless SetupEmails.layout_shows_messages?(layout))].compact
        [layout.name, missing]
      end
    end

    private

    def gt(key, **) = I18n.t("radiant_membership_manager.admin.setup_guide.#{key}", **)
    def accounting = Accounting.current
    def organisation = @organisation ||= RadiantMembershipManager.organisation
    def config(key) = ::Radiant::Config[key].to_s.gsub("\r\n", "\n")
    def setting(name) = config("membership.#{name}")
    def set_group(kind) = RadiantReader::Group.find_by(id: config(SetupGroups.key(kind)).presence)
    def price(typed) = @guide.price(typed)
    def amount(typed) = typed.to_s.delete("$, ")

    # The account code typed, or the one that's there. Without an accounting
    # system it goes nowhere, but some settings must have one.
    def code(answer) = @guide.asks_codes? ? @guide[answer].to_s : @guide[answer].presence || SetupGuide::NO_CODE

    def job(kind, name)
      group = set_group(kind)
      Job.new(kind:, group:, name: name.to_s, there: (named(name) unless group))
    end

    def named(name) = RadiantReader::Group.where(friends: false).find { _1.name.to_s.casecmp?(name.to_s) }

    def magazine_settings
      new = { "magazine.name": @guide["magazine_name"], "magazine.format": electronic? ? "electronic" : "posted",
              "magazine.member_pricing": @guide["magazine_pricing"], "magazine.without_membership?": @guide["magazine_alone"] == "yes" }
      new.merge!("magazine.member_price": amount(@guide["magazine_price"]), "magazine.member_account_code": code("magazine_code")) if one_price?
      new
    end

    def payment_settings
      new = { bank_account: (@guide["bank_account"] if bank?) }
      return new unless website?

      percent = card? ? @guide["surcharge_percent"].presence || "0" : "0"
      new.merge!(payment_provider: (@guide["payment_provider"] if card?), surcharge_percent: percent)
      new[:surcharge_account_code] = code("surcharge_code") if card? && surcharge?
      new
    end

    def surcharge? = price(@guide["surcharge_percent"])&.positive?

    def tax_settings
      new = { currency: @guide["currency"].to_s.upcase }
      return new.merge(tax_number: "") if @guide["taxed"] == "no"

      # The number's label is only made up for a number that's new.
      label = "#{@guide["tax_name"]}#" if setting("tax_label").blank? && setting("tax_number").blank?
      new.merge(tax_name: @guide["tax_name"], tax_number: @guide["tax_number"], tax_label: label || setting("tax_label"))
    end

    # The newsletter group's name can't be one that does something else.
    def newsletter_problems
      return [gt("problems.choose")] unless %w[yes no].include?(@guide["has_newsletter"])

      jobs.reject { _1.kind == "magazine" }.flat_map { |job| job_problems(job) }
    end

    def job_problems(job)
      return [gt("problems.newsletter_name")] if job.name.blank?

      other = named(job.name)
      return [gt("problems.group_twice", name: job.name)] if to_be_made.any? { _1.casecmp?(job.name) } || jobs.count { _1.name.casecmp?(job.name) } > 1
      return [] if other.nil? || other == job.group

      job.group || taken?(other, job.kind) ? [gt("problems.job_taken", name: job.name)] : []
    end

    # Whether a group has another job, or is among the members' groups.
    def taken?(group, kind)
      return false unless group

      SetupGroups::KINDS.any? { |other| other != kind && set_group(other) == group } || [group.id, *group.ancestor_ids].include?(organisation.members_group_id)
    end

    def to_be_made
      groups = @guide.groups
      groups.special_rows.select { _1.choice == SetupGroups::NEW }.map(&:name) +
        groups.kinds.each_index.flat_map { |i| [*(groups.word(i) unless groups.there_already?(i)), *groups.new_rows(i).map { _1["name"].to_s }] }
    end

    def magazine_problems
      return [gt("problems.choose")] unless %w[yes no].include?(@guide["has_magazine"])
      return [] unless magazine?

      found = []
      found << gt("problems.magazine_name") if @guide["magazine_name"].blank?
      return found << gt("problems.magazine_pricing") unless PRICING.include?(@guide["magazine_pricing"])

      found << gt("problems.magazine_price") if one_price? && price(@guide["magazine_price"]).nil?
      found << gt("problems.codes") if one_price? && @guide.asks_codes? && @guide["magazine_code"].blank?
      found << gt("problems.answer_all") unless %w[yes no].include?(@guide["magazine_alone"])
      found.concat(job_problems(magazine_job)) if magazine_job && @guide["magazine_name"].present?
      found
    end

    def tiers_problems
      names = tiers.map { _1["name"].to_s }
      return [gt("problems.tier_names")] if names.any?(&:blank?)

      found = names.uniq(&:downcase).select { |name| names.many? { _1.casecmp?(name) } }.map { gt("problems.level_twice", name: _1) }
      return found unless tiers_priced?

      found << gt("problems.tier_prices") if tiers.any? { price(_1["price"]).nil? }
      found << gt("problems.codes") if @guide.asks_codes? && tiers.any? { _1["code"].blank? }
      found
    end

    def paying_problems
      return [gt("problems.choose")] unless ways.include?(pay_by)

      found = []
      found << gt("problems.bank_account") if bank? && @guide["bank_account"].blank?
      return found unless card?

      found << gt("problems.provider") unless providers.any? { _2 == @guide["payment_provider"] }
      percent = wrong("surcharge_percent", @guide["surcharge_percent"].presence || "0")
      found << percent if percent
      found << gt("problems.surcharge_code") if percent.nil? && surcharge? && @guide.asks_codes? && @guide["surcharge_code"].blank?
      found
    end

    def tax_problems
      return [gt("problems.answer_all")] unless %w[yes no].include?(@guide["taxed"])

      found = [(@guide["currency"].blank? ? gt("problems.currency") : wrong("currency", @guide["currency"].upcase))].compact
      return found if @guide["taxed"] == "no"

      found + %w[tax_name tax_number].select { @guide[_1].blank? }.map { gt("problems.#{_1}") }
    end

    def accounts_problems
      return [gt("problems.financial_year_end")] if @guide["financial_year_end"].blank?

      own = accounting.setup_fields.filter_map do |answer, key|
        message = accounting.problem(key, @guide[answer]) if @guide[answer].present?
        "#{I18n.t("config.#{key}")} #{message}" if message
      end
      [wrong("financial_year_end", @guide["financial_year_end"]), *own].compact
    end

    def donations_problems
      return [gt("problems.choose")] unless %w[yes no].include?(@guide["has_donations"])
      return [] unless donations?

      [(gt("problems.fund_name") if @guide["fund_name"].blank?), (gt("problems.codes") if @guide.asks_codes? && @guide["fund_code"].blank?)].compact
    end

    def layout_problems = ::Layout.exists?(name: @guide["layout"]) ? [] : [gt("problems.layout")]

    # Nobody can register without the first two.
    def emails_problems
      missing = drafts.select { |draft| SetupEmails::LINKS.key?(draft.function) && draft.message.nil? && draft.subject.empty? && draft.body.empty? }
      missing.map { SetupEmails.st("emails.errors.incomplete", name: SetupEmails.st("emails.names.#{_1.function}")) } + emails.check
    end

    # A setting's own check.
    def wrong(name, value)
      return if value.blank?

      key = "membership.#{name}"
      message = Organisation.send(:problem, Organisation::SETTINGS.find { _1.key == key }.type, value)
      "#{I18n.t("config.#{key}")} #{message}" if message
    end

    # A delivery area that's there keeps only what's changed.
    def tiers_from(posted)
      posted = posted.respond_to?(:values) ? posted.values : Array(posted)
      posted.first(MOST + offered_tiers.size).filter_map do |row|
        given = TIER_ROW.select { row.key?(_1) }.to_h { |field| [field, row[field].to_s.strip] }
        next given if row["key"].blank?

        tier = offered_tiers.find { _1.key == row["key"].to_s } or next
        there = tier_row(tier)
        given.reject { |field, value| value == there[field] || (field == "price" && price(value) && price(value) == price(there[field])) }.merge("key" => tier.key)
      end
    end

    def tier_row(tier)
      { "key" => tier.key, "name" => tier.name.to_s, "price" => (tier.price_per_copy ? format("%.2f", tier.price_per_copy) : ""), "code" => tier.current_account_code.to_s }
    end

    def make_tiers!
      taken = MagazineTierRecord.pluck(:key)
      position = MagazineTierRecord.maximum(:position).to_i
      new_tiers.each do |row|
        base = row["name"].parameterize.presence || "area"
        key = [base, *(2..taken.size + 2).map { "#{base}-#{_1}" }].find { !taken.include?(_1) }
        taken << key
        MagazineTierRecord.create!(key:, name: row["name"], price_per_copy: (price(row["price"]) if tiers_priced?), position: position += 1, active: true,
                                   current_account_code: row["code"].presence || SetupGuide::NO_CODE)
      end
    end

    # The emails, as they've been changed. They have the organisation's name
    # in them, as typed here.
    def emails
      changed = @guide["emails"] || {}
      SetupEmails.new(SetupEmails::FUNCTIONS.to_h { |function| [function, usual_email(function).merge((changed[function] || {}).symbolize_keys)] })
    end

    # A site that's been set up without a welcome email is taken to want none.
    def usual_email(function)
      return { subject: "", body: "" } if function == "welcome" && config("reader.layout").present?

      %i[subject body].to_h { |part| [part, SetupEmails.usual(function, part, @guide["name"]).strip] }
    end

    # Only what's changed is kept, so the rest follows the organisation's name.
    def emails_from(posted)
      SetupEmails::FUNCTIONS.to_h do |function|
        usual = usual_email(function)
        row = posted.respond_to?(:[]) ? posted[function] : nil
        [function, %w[subject body].select { row&.key?(_1) }.to_h { |part| [part, row[part].to_s.gsub("\r\n", "\n").strip] }.reject { |part, value| value == usual[part.to_sym] }]
      end.reject { |_, parts| parts.empty? }
    end
  end
end
