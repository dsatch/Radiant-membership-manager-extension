require "uri"

module RadiantMembershipManager
  # The organisation using the membership manager, from its settings on
  # Radiant's Settings screen (membership.*). Nothing about any one
  # organisation is written into the code: names, addresses, emails, tax
  # details, the logo and member-facing text all come from here.
  #
  # Secrets (the payment gateway key, Xero credentials) don't belong here:
  # every admin can see the Settings screen. They go in Rails' encrypted
  # credentials.
  class Organisation
    Setting = Data.define(:key, :type, :default, :required, :description)

    SETTINGS = [
      Setting.new("membership.name", :text, nil, true, "The organisation's full name"),
      Setting.new("membership.short_name", :text, nil, false, "A short name or acronym, used in emails and messages. Blank uses the full name"),
      Setting.new("membership.website", :url, nil, true, "The organisation's website, such as https://www.example.org"),
      Setting.new("membership.contact_email", :email, nil, false, "The general contact address shown on receipts and forms"),
      Setting.new("membership.sender_email", :email, nil, true, "The address emails to members are sent from, usually a no-reply address"),
      Setting.new("membership.reply_to_email", :email, nil, false, "Where replies to those emails go. Blank uses the sender address"),
      Setting.new("membership.back_office_emails", :email_list, nil, false, "Who is told about new members, renewals and adverts, separated by commas"),
      Setting.new("membership.postal_address", :multiline, nil, false, "The postal address printed on forms and receipts, one line per line"),
      Setting.new("membership.phone", :text, nil, false, "Phone number for forms and receipts"),
      Setting.new("membership.fax", :text, nil, false, "Fax number for forms and receipts, if any"),
      Setting.new("membership.tax_label", :text, nil, false, "What the tax number is called, such as GST#"),
      Setting.new("membership.tax_number", :text, nil, false, "The organisation's tax number"),
      Setting.new("membership.charity_statement", :multiline, nil, false, "Printed on donation receipts, if the organisation is a registered charity"),
      Setting.new("membership.logo_url", :url, nil, false, "The logo for printed forms and emails"),
      Setting.new("membership.currency", :currency, "NZD", true, "The three-letter currency code for prices and invoices"),
      Setting.new("membership.member_id_label", :text, "Member ID", true, "What members' numbers are called"),
      Setting.new("membership.secretary_group_id", :group_id, nil, true,
                  "The reader group of the organisation's secretaries, such as 219"),
      Setting.new("membership.roles_group_id", :group_id, nil, false,
                  "The reader group that holds the organisation's other member roles: every group below it, such " \
                  "as Councillors or Treasurers, is a role"),
      Setting.new("membership.subscriptions_group_id", :group_id, nil, false,
                  "The reader group that holds the groups a subscription gives: every group below it, at any " \
                  "depth, such as Branches and each branch, is for members only. Blank leaves the past members " \
                  "report out"),
      Setting.new("membership.newsletters_group_id", :group_id, nil, false,
                  "The reader group that holds the newsletter groups: every group below it is a newsletter readers " \
                  "can opt into"),
      Setting.new("membership.past_members_group_id", :group_id, nil, false,
                  "The reader group for past members, outside the subscriptions group"),
      Setting.new("membership.non_renewed_members_group_id", :group_id, nil, false,
                  "The reader group for members who didn't renew last year, outside the subscriptions group"),
      Setting.new("membership.special_cases", :special_cases, nil, false,
                  "The special cases staff can enter on a reader, one per line as a name and its code, such as " \
                  "Life member = 107 or Complimentary magazine = 102"),
      Setting.new("membership.reports.group_columns", :group_columns, nil, false,
                  "Extra yes/no columns in the magazine deliveries and expiries reports, one per line as a heading and a " \
                  "reader group's id, such as indigenous_group_member = 209"),
      Setting.new("membership.reports.newsletter_group_id", :group_id, nil, false,
                  "The newsletter selection report lists readers of this group (such as a newsletter's mailing list) " \
                  "who are also in any of the groups below. Blank leaves the report out"),
      Setting.new("membership.reports.newsletter_target_group_ids", :group_ids, nil, false,
                  "The groups for the newsletter selection report, as ids separated by commas, such as 232, 237, 255"),
      Setting.new("membership.placeholder_email_domain", :text, nil, false, "Members without an email address are given one like 1234@this-domain, so they can be left out of emails"),
      Setting.new("membership.surcharge_percent", :percent, "0", true, "The card surcharge on online payments, as a percentage such as 2.3. 0 for none"),
      Setting.new("membership.financial_year_end", :month_day, "12-31", true, "The last day of the financial year, as month-day, such as 03-31"),
      Setting.new("membership.features.levels?", :boolean, "false", true, "Membership levels, such as small, medium and large. Off: there's one level"),
      Setting.new("membership.features.branches?", :boolean, "false", true, "Branches and action groups, with their levies and admin pages"),
      Setting.new("membership.branches.tracking_category", :text, "Branch", true, "The Xero tracking category for branch and admin levy lines"),
      Setting.new("membership.branches.action_group_tracking_category", :text, "Sub Group", true, "The Xero tracking category for action group lines"),
      Setting.new("membership.features.magazine?", :boolean, "false", true, "Magazine subscriptions and deliveries"),
      Setting.new("membership.magazine.name", :text, "Magazine", true, "The magazine's name, as members see it"),
      Setting.new("membership.magazine.member_pricing", :choice, "flat", true,
                  "How members pay for the magazine: flat (one copy at the members' price, wherever they live), " \
                  "tier (they choose a delivery tier and number of copies), or optional (as tier, but only if they want it)"),
      Setting.new("membership.magazine.member_price", :amount, nil, false, "The members' yearly price for one copy, when members pay a flat price"),
      Setting.new("membership.magazine.member_account_code", :text, nil, false, "The Xero account for the members' flat price"),
      Setting.new("membership.magazine.member_advance_account_code", :text, nil, false, "The Xero account for the members' flat price paid in advance. Blank uses the one above"),
      Setting.new("membership.magazine.free_for_life_members?", :boolean, "true", true, "Whether life members get the magazine free"),
      Setting.new("membership.magazine.without_membership?", :boolean, "false", true,
                  "Whether people can subscribe to the magazine alone, without a membership level or the admin levy"),

      Setting.new("membership.features.donations?", :boolean, "false", true, "Donations at checkout, with tax receipts"),
      Setting.new("membership.donations.fund_name", :text, nil, false, "The fund contributions go to, such as Research Fund"),
      Setting.new("membership.donations.account_code", :text, nil, false, "The Xero account for contributions"),
      Setting.new("membership.donations.signatory", :multiline, nil, false, "The lines under the signature on donation receipts: a name, a title, the organisation"),
      Setting.new("membership.donations.signature_url", :url, nil, false, "An image of the signature for donation receipts")
    ].freeze

    FEATURES = %i[levels branches magazine donations].freeze
    MAGAZINE_PRICING = %w[flat tier optional].freeze
    EMAIL = /\A[^@\s,<>]+@[^@\s,<>]+\.[^@\s,<>]+\z/

    class Invalid < StandardError
      attr_reader :errors
      def initialize(errors)
        @errors = errors
        super(errors.map { |key, message| "#{key} #{message}" }.join("; "))
      end
    end

    # The settings' defaults, as Radiant's settings would hold them.
    def self.defaults = SETTINGS.to_h { |s| [s.key, s.default] }

    # The problems with a set of settings, as [key, message] pairs.
    def self.errors(values)
      values = defaults.merge(values.to_h.transform_keys(&:to_s))
      problems = SETTINGS.filter_map do |setting|
        value = values[setting.key].to_s.strip
        next [setting.key, "can't be blank"] if value.empty? && setting.required
        next if value.empty?
        message = problem(setting.type, value)
        [setting.key, message] if message
      end
      if values["membership.features.donations?"].to_s.strip == "true"
        problems.concat(Donations.errors(fund_name: values["membership.donations.fund_name"], account_code: values["membership.donations.account_code"]))
      end
      # The newsletter selection report needs both of its group settings, or neither.
      newsletter = %w[membership.reports.newsletter_group_id membership.reports.newsletter_target_group_ids]
      set = newsletter.map { |key| !values[key].to_s.strip.empty? }
      if set.uniq.size > 1
        missing = newsletter[set.index(false)]
        problems << [missing, "can't be blank when the other newsletter selection setting is set"]
      end
      # The flat price needs a price and an account, but only when it's used.
      if values["membership.features.magazine?"].to_s.strip == "true" && values["membership.magazine.member_pricing"].to_s.strip == "flat"
        %w[membership.magazine.member_price membership.magazine.member_account_code].each do |key|
          problems << [key, "can't be blank when members pay a flat price for the magazine"] if values[key].to_s.strip.empty?
        end
      end
      problems
    end

    def self.problem(type, value)
      case type
      when :url then "must be a web address starting with http:// or https://" unless value.match?(%r{\Ahttps?://[^\s/]+\.[^\s]+\z})
      when :email then "must be an email address" unless value.match?(EMAIL)
      when :email_list then "must be email addresses separated by commas" unless value.split(",").map(&:strip).all? { |e| e.match?(EMAIL) }
      when :currency then "must be a three-letter code such as NZD" unless value.match?(/\A[A-Z]{3}\z/)
      when :percent then "must be a percentage from 0 to 100" unless value.match?(/\A\d+(\.\d+)?\z/) && BigDecimal(value) <= 100
      when :boolean then "must be true or false" unless %w[true false].include?(value)
      when :group_id then "must be a reader group's id, a whole number" unless value.match?(/\A\d+\z/)
      when :group_ids then "must be reader group ids separated by commas" unless value.split(",").map(&:strip).all? { |id| id.match?(/\A\d+\z/) }
      when :group_columns
        "must be one heading and group id per line, such as indigenous_group_member = 209" unless
          value.lines.map(&:strip).reject(&:empty?).all? { |line| line.match?(/\A[^=]*[^=\s][^=]*=\s*\d+\z/) }
      when :special_cases
        "must be one name and code per line, such as Life member = 107" unless
          value.lines.map(&:strip).reject(&:empty?).all? { |line| line.match?(/\A[^=]*[^=\s][^=]*=\s*\S+\z/) }
      when :choice then "must be one of #{MAGAZINE_PRICING.join(', ')}" unless MAGAZINE_PRICING.include?(value)
      when :amount then "must be an amount such as 50 or 49.50" unless value.match?(/\A\d+(\.\d{1,2})?\z/)
      when :month_day
        month, day = value.split("-", 2).map { |part| Integer(part, 10) rescue nil }
        "must be a date as month-day, such as 12-31" unless month && day && Date.valid_date?(2001, month, day)
      end
    end
    private_class_method :problem

    # Reads the settings, raising Invalid if any are missing or wrong.
    def self.from_settings(values)
      problems = errors(values)
      raise Invalid, problems if problems.any?
      new(defaults.merge(values.to_h.transform_keys(&:to_s)))
    end

    def initialize(values)
      @values = values.transform_values { |v| v.nil? ? nil : v.to_s.strip }.freeze
    end

    def [](key) = present(@values["membership.#{key}"])

    def name = self[:name]
    def short_name = self[:short_name] || name
    def website = self[:website]
    def website_host = URI(website).host.delete_prefix("www.")
    def contact_email = self[:contact_email]
    def sender_email = self[:sender_email]
    def reply_to_email = self[:reply_to_email] || sender_email
    def back_office_emails = self[:back_office_emails].to_s.split(",").map(&:strip).reject(&:empty?)
    def postal_address_lines = self[:postal_address].to_s.lines.map(&:strip).reject(&:empty?)
    def phone = self[:phone]
    def fax = self[:fax]
    def tax_label = self[:tax_label]
    def tax_number = self[:tax_number]
    def charity_statement = self[:charity_statement]
    def logo_url = self[:logo_url]
    def currency = self[:currency]
    def member_id_label = self[:member_id_label]
    def placeholder_email_domain = self[:placeholder_email_domain]

    # "Name <address>", for an email's From line.
    def sender = "#{short_name} <#{sender_email}>"

    # The surcharge rate as a fraction, as Surcharge takes it: 2.3 is 0.023.
    def surcharge_rate = BigDecimal(self[:surcharge_percent]) / 100

    def financial_year
      month, day = self[:financial_year_end].split("-").map { |part| Integer(part, 10) }
      FinancialYear.new(end_month: month, end_day: day)
    end

    def levels? = feature?(:levels)
    def donations? = feature?(:donations)

    # The donations' settings, for Donations. Nil unless donations are on.
    def donations_settings
      return unless donations?
      { fund_name: self[:"donations.fund_name"], account_code: self[:"donations.account_code"],
        signatory: self[:"donations.signatory"], signature_url: self[:"donations.signature_url"] }
    end
    def branches? = feature?(:branches)

    # The branches' settings, for Branches. Nil unless branches are on.
    def branches_settings
      return unless branches?
      { tracking_category: self[:"branches.tracking_category"],
        action_group_tracking_category: self[:"branches.action_group_tracking_category"] }
    end
    def magazine? = feature?(:magazine)

    # The reports' extra yes/no columns: heading => group id.
    def report_group_columns = named_groups(:"reports.group_columns")

    # The secretaries' reader group. Every organisation has one.
    def secretary_group_id = Integer(self[:secretary_group_id], 10)

    # The parent groups: every group below each is a member role, a
    # member-only group, or a newsletter. Nil if not set.
    def roles_group_id = group_id(:roles_group_id)
    def subscriptions_group_id = group_id(:subscriptions_group_id)
    def newsletters_group_id = group_id(:newsletters_group_id)

    # The status groups, outside the subscriptions group. Nil if not set.
    def past_members_group_id = group_id(:past_members_group_id)
    def non_renewed_members_group_id = group_id(:non_renewed_members_group_id)

    # The special cases staff enter on readers: name => code, such as
    # "Life member" => "107".
    def special_cases
      self[:special_cases].to_s.lines.map(&:strip).reject(&:empty?).to_h do |line|
        name, code = line.split("=", 2).map(&:strip)
        [name, code]
      end
    end

    # The marketplace's member groups, from the marketplace gem's own
    # setting, marketplace.member_group_ids (group ids separated by
    # commas), read by name so this gem doesn't depend on that one. Empty
    # without it.
    def marketplace_group_ids = @values["marketplace.member_group_ids"].to_s.split(",").map(&:strip).reject(&:empty?).map { |id| Integer(id, 10) }

    # The newsletter selection report's groups, for NewsletterSelection:
    # { group_id:, target_group_ids: }. Nil unless both are set.
    def newsletter_selection_settings
      group, targets = self[:"reports.newsletter_group_id"], self[:"reports.newsletter_target_group_ids"]
      return unless group && targets
      { group_id: Integer(group, 10), target_group_ids: targets.split(",").map { |id| Integer(id.strip, 10) } }
    end

    def group_id(key) = self[key] && Integer(self[key], 10)
    private :group_id

    # "Name = group id" lines, as name => group id.
    def named_groups(key)
      self[key].to_s.lines.map(&:strip).reject(&:empty?).to_h do |line|
        name, group_id = line.split("=", 2).map(&:strip)
        [name, Integer(group_id, 10)]
      end
    end
    private :named_groups

    # The magazine's settings, for Magazine. Nil unless the magazine is on.
    def magazine_settings
      return unless magazine?
      { name: self[:"magazine.name"], member_pricing: self[:"magazine.member_pricing"].to_sym,
        member_price: self[:"magazine.member_price"],
        member_account_codes: { current: self[:"magazine.member_account_code"], advance: self[:"magazine.member_advance_account_code"] }.compact,
        free_for_life_members: self[:"magazine.free_for_life_members?"] == "true",
        without_membership: self[:"magazine.without_membership?"] == "true" }
    end

    def feature?(name)
      raise ArgumentError, "unknown feature #{name}; features are #{FEATURES.join(', ')}" unless FEATURES.include?(name.to_sym)
      self[:"features.#{name}?"] == "true"
    end

    # Whether an email address is one given to a member without one: digits
    # at the placeholder domain, as the old has_real_email_address? check
    # had with a fixed domain. No domain set means every address is real.
    def placeholder_email?(email)
      return false unless placeholder_email_domain
      email.to_s.match?(/\d+@#{Regexp.escape(placeholder_email_domain)}\z/i)
    end

    # The values member-facing text can use, as in
    # "Thanks for registering with %{short_name}."
    def interpolations
      { name:, short_name:, website:, website_host:, sender_email:, member_id_label:,
        contact_email: contact_email.to_s, tax_label: tax_label.to_s, tax_number: tax_number.to_s }
    end

    private

    def present(value) = value.nil? || value.empty? ? nil : value
  end
end
