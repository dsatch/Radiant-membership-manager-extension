require "radiant_membership_manager/xero/payment_methods"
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
      Setting.new("membership.tax_name", :text, "GST", true, "What the tax in prices is called, such as GST or VAT, as in \"GST Inclusive Total\""),
      Setting.new("membership.bank_account", :text, nil, false,
                  "The bank account members can pay into by direct credit, printed on invoices and renewal forms. Blank: no direct credit"),
      Setting.new("membership.take_payments?", :boolean, "true", true,
                  "Members choose their subscription and pay for it on the website. Off: they can't, and are made members, or " \
                  "renewed, at the price of their level. A price of $0 counts as paid at once. For any other they're sent an " \
                  "invoice, and staff record the payment"),
      Setting.new("membership.new_members_need_approval?", :boolean, "false", true,
                  "People who want to join send an application, which an administrator approves or declines in Readers → " \
                  "Applications. Nobody becomes a member by applying. Renewals need no approval"),
      Setting.new("membership.rules_path", :path, nil, false,
                  "The page with the membership rules, such as /membership/rules. People joining tick a box to agree to them, " \
                  "with a link to the page. Blank: no box"),
      Setting.new("membership.payment_provider", :payment_provider, nil, false,
                  "Who takes online payments, from the payment provider extensions installed. Blank: no online payments"),
      Setting.new("membership.direct_credit_note", :direct_credit_note,
                  "For Direct Crediting - Account No. %{account} - give your %{member_id_label} and name for reference:", true,
                  "The direct-credit line on invoices and renewal forms, followed by the member's number and name. " \
                  "%{account} is the bank account; %{member_id_label} is what members' numbers are called"),
      Setting.new("membership.charity_statement", :multiline, nil, false, "Printed on donation receipts, if the organisation is a registered charity"),
      Setting.new("membership.logo_url", :url, nil, false, "The logo for printed forms and emails"),
      Setting.new("membership.currency", :currency, "NZD", true, "The three-letter currency code for prices and invoices"),
      Setting.new("membership.member_id_label", :text, "Member ID", true, "What members' numbers are called"),
      Setting.new("membership.secretary_group_id", :group_id, nil, false,
                  "The reader group of the organisation's secretaries, such as 219. Blank if groups have no secretaries"),
      Setting.new("membership.roles_group_id", :group_id, nil, false,
                  "The reader group that holds the organisation's other member roles: every group below it, such " \
                  "as Councillors or Treasurers, is a role"),
      Setting.new("membership.members_group_id", :group_id, nil, false,
                  "The members group, such as Members or Subscriptions: every member with an active subscription is " \
                  "in it, and every group below it, at any depth, is one a subscription can include, such as " \
                  "Branches and each branch. A group with groups below it is a heading. Blank leaves the past " \
                  "members report out"),
      Setting.new("membership.newsletter_group_id", :group_id, nil, false,
                  "The newsletter group: readers in it have opted in to newsletters, which go to any groups chosen " \
                  "with \"subscribed to newsletter\". Its box is shown and ticked on the registration form, and people join " \
                  "it when they confirm their email address. Readers can untick it in their account settings, and " \
                  "admins on the reader's page"),
      Setting.new("membership.non_members_group_id", :group_id, nil, false,
                  "Not yet a member. The reader group for people who have registered but haven't joined, outside the " \
                  "members group, so you can send them messages. People are put in it when they confirm their email " \
                  "address, or when they're registered by someone else, and leave it when they join. Keep the group " \
                  "private, and don't restrict pages to it"),
      Setting.new("membership.past_members_group_id", :group_id, nil, false,
                  "The reader group for past members, outside the members group"),
      Setting.new("membership.non_renewed_members_group_id", :group_id, nil, false,
                  "The reader group for members who didn't renew last year, outside the members group"),
      Setting.new("membership.resigned_group_id", :group_id, nil, false,
                  "The reader group staff add a member to when they resign, outside the members group. Re-applying " \
                  "subscription groups leaves its readers alone"),
      Setting.new("membership.special_cases", :special_cases, nil, false,
                  "The special cases staff can enter on a reader, one per line as a name and its code, such as " \
                  "Life member = 107 or Complimentary magazine = 102"),
      Setting.new("membership.pricing.life_member_codes", :codes, nil, false,
                  "The special cases (codes, separated by spaces) of life members: fees set as free for life members " \
                  "are free, and so is the main group's levy. Such as 107 101"),
      Setting.new("membership.pricing.main_group_levy_waived_codes", :codes, nil, false,
                  "The special cases whose main group's levy alone is free, such as a paid branch life member (111)"),
      Setting.new("membership.pricing.group_levies_waived_codes", :codes, nil, false,
                  "Without main groups: the special cases whose subscription groups' levies are all free"),
      Setting.new("membership.pricing.complimentary_magazine_codes", :codes, nil, false,
                  "The special cases who get the magazine free, such as a complimentary copy (102)"),
      Setting.new("membership.print_notes", :code_notes, nil, false,
                  "Notes printed on the invoices and renewal forms of members with a special case, one per line as " \
                  "the code and the note, such as 107 = As you are a Life Member, your base subscription is paid by the association."),
      Setting.new("membership.group_roles", :group_roles, nil, false,
                  "This lists which officer roles your groups can have, not who holds them: each group's home page names " \
                  "its own officers, in fields such as president_reader_id. Enter one role per line, as the field's name " \
                  "without _reader_id, such as treasurer. Group admins give the roles on their group's pages, and page " \
                  "tags such as <r:president:reader> show who has them. Adding a group id is optional, and only for a " \
                  "reader group that collects everyone with that role across all your groups, such as a Presidents " \
                  "group you send messages to. Enter it as president = 216, where 216 is that Presidents group's id, " \
                  "not the id of the group the president serves. Anyone given the role on a group admin page then " \
                  "joins that group, and leaves it when they no longer have the role in any group"),
      Setting.new("membership.group_lists", :group_lists, nil, false,
                  "Lists of groups for page tags, one per line as the list's name, in the plural, and the reader group that " \
                  "holds them, such as branches = 202, or teams = 202 for <r:teams>. <r:branches:each> then goes through every group directly below it, " \
                  "<r:branches:each:group:name> shows each one's name, and <r:branch id=\"203\"> is one of them"),
      Setting.new("membership.reports.group_columns", :group_columns, nil, false,
                  "Extra yes/no columns in the magazine deliveries and expiries reports, one per line as a heading and a " \
                  "reader group's id, such as indigenous_group_member = 209"),
      Setting.new("membership.reports.newsletter_group_id", :group_id, nil, false,
                  "The newsletter selection report lists readers of this group (such as a newsletter's mailing list) " \
                  "who are also in any of the groups below. Blank leaves the report out"),
      Setting.new("membership.reports.newsletter_target_group_ids", :group_ids, nil, false,
                  "The groups for the newsletter selection report, as ids separated by commas, such as 232, 237, 255"),
      Setting.new("membership.placeholder_email_domain", :text, nil, false, "Members without an email address are given one like 1234@this-domain, so they can be left out of emails"),
      Setting.new("membership.surcharge_percent", :percent, "0", true,
                  "The card surcharge on online payments, as a percentage such as 1.5. 0 for none. It's added to " \
                  "every card payment, debit or credit. Many countries ban or cap card surcharges (the UK and EU, " \
                  "Australia, parts of the US and Canada), and where they're allowed they must usually be no more " \
                  "than what card payments cost you: check the law where you are and your card fees before setting one"),
      Setting.new("membership.surcharge_account_code", :text, nil, false, "The Xero account for card surcharges, needed when there is one"),
      Setting.new("membership.after_signup_path", :path, nil, false,
                  "The page new readers go to once they've registered, such as /join/registered. Blank: their account page"),
      Setting.new("membership.marketplace_listing_path", :path, nil, false,
                  "The company listing page, such as /adverts/edit_company_listing. Marketplace members are offered a link to it as " \
                  "a last step after paying online. Blank: no link"),
      Setting.new("membership.help_path", :path, nil, false,
                  "A page that helps members choose a subscription, linked as Help from the subscription form. Blank: no link"),
      Setting.new("membership.subscription_form_path", :path, nil, false,
                  "A printable subscription form, such as a PDF, for people who'd rather post it in, linked from the " \
                  "registration page. Blank: no link"),
      Setting.new("membership.features.subscription_on_details?", :boolean, "true", true,
                  "The member's account page shows their subscription, with its options and tax invoices. Off: contact details only"),
      Setting.new("membership.features.group_friends?", :boolean, "false", true,
                  "Groups can have friends: people who are registered but haven't joined, in a friends group below the group " \
                  "itself. Add one from a group's page. Its group admins can then register friends, message them and remove " \
                  "them. Friends who join the group stop being friends"),
      Setting.new("membership.xero.invoices_since", :date, nil, false,
                  "The first day whose orders are sent to Xero as invoices, such as 2020-01-01. Blank: every order"),
      Setting.new("membership.xero.payment_methods", :payment_methods, nil, false,
                  "How a payment recorded in Xero was made, by the bank account it went into: one Xero account code " \
                  "and payment method per line, such as 1-1000 = Direct Debit. Payments into other accounts count as " \
                  "Credit Card. Methods: #{Xero::PaymentMethods::METHODS.join(', ')}"),
      Setting.new("membership.financial_year_end", :month_day, "12-31", true, "The last day of the financial year, as month-day, such as 03-31"),
      Setting.new("membership.features.levels?", :boolean, "false", true, "Membership levels, such as small, medium and large. Off: there's one level"),
      Setting.new("membership.features.main_group?", :boolean, "false", true,
                  "Each member chooses one of their subscription groups as their main group, such as a main branch or team: " \
                  "its levy is free for life members, and the admin levy goes to its accounts"),
      Setting.new("membership.main_group_label", :text, "main group", true, "What a member's main group is called, such as main branch or main team"),
      Setting.new("membership.subscription_groups.tracking_category", :text, "Subscription group", true,
                  "The Xero tracking category for subscription group levies and the admin levy, named by group"),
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

    FEATURES = %i[levels main_group magazine donations subscription_on_details group_friends].freeze
    # What the direct-credit line can fill in.
    DIRECT_CREDIT_NAMES = %w[account member_id_label].freeze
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
      # Main groups are chosen from the groups below the members group.
      if values["membership.features.main_group?"].to_s.strip == "true" && values["membership.members_group_id"].to_s.strip.empty?
        problems << ["membership.members_group_id", "can't be blank when members choose a main group"]
      end
      # Members leave the Registered group, so it can't be the members group.
      non_members = values["membership.non_members_group_id"].to_s.strip
      if !non_members.empty? && non_members == values["membership.members_group_id"].to_s.strip
        problems << ["membership.non_members_group_id", "can't be the members group"]
      end
      # Pricing codes must be special cases.
      codes = values["membership.special_cases"].to_s.lines.filter_map { |line| line.split("=", 2)[1]&.strip }
      %w[life_member main_group_levy_waived group_levies_waived].each do |rule|
        key = "membership.pricing.#{rule}_codes"
        unknown = values[key].to_s.split - codes
        problems << [key, "has codes that aren't special cases: #{unknown.join(' ')}"] if unknown.any?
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
      # A surcharge needs an account to go to.
      percent = values["membership.surcharge_percent"].to_s.strip
      if problem(:percent, percent).nil? && BigDecimal(percent).positive? && values["membership.surcharge_account_code"].to_s.strip.empty?
        problems << ["membership.surcharge_account_code", "can't be blank when there's a card surcharge"]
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
      when :date then "must be a date as year-month-day, such as 2020-01-01" unless value.match?(/\A\d{4}-\d{2}-\d{2}\z/) && Date.valid_date?(*value.split("-").map(&:to_i))
      when :path then "must be a page on this site, starting with /, such as /join/registered" unless value.match?(%r{\A/[^\s]*\z})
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
      when :group_roles
        "must be one field per line, with its group id if it has one, such as newsletter_editor = 214" unless
          value.lines.map(&:strip).reject(&:empty?).all? { |line| line.match?(/\A[a-z][a-z0-9_]*(\s*=\s*\d+)?\z/) }
      when :group_lists
        "must be one list and group id per line, such as branches = 202" unless
          value.lines.map(&:strip).reject(&:empty?).all? { |line| line.match?(/\A[a-z][a-z0-9_]*\s*=\s*\d+\z/) }
      when :payment_methods
        "must be one Xero account code and payment method per line, such as 1-1000 = Direct Debit, the method one of " \
        "#{Xero::PaymentMethods::METHODS.join(', ')}" unless value.lines.map(&:strip).reject(&:empty?).all? do |line|
          code, method = line.split("=", 2).map(&:strip)
          !code.to_s.empty? && Xero::PaymentMethods::METHODS.include?(method)
        end
      when :payment_provider then "must be a payment provider's key, such as windcave" unless value.match?(/\A[a-z0-9_]+\z/)
      when :direct_credit_note
        names = value.scan(/%\{([^}]*)\}/).flatten
        if !names.include?("account") then "must include %{account}, where the bank account goes"
        elsif (unknown = names - DIRECT_CREDIT_NAMES).any? then "can only fill in #{DIRECT_CREDIT_NAMES.map { "%{#{_1}}" }.join(' and ')}, not %{#{unknown.first}}"
        end
      when :code_notes
        "must be one code and note per line, such as 107 = As you are a Life Member..." unless
          value.lines.map(&:strip).reject(&:empty?).all? { |line| line.match?(/\A\d+\s*=\s*\S/) }
      when :special_cases
        "must be one name and code per line, such as Life member = 107" unless
          value.lines.map(&:strip).reject(&:empty?).all? { |line| line.match?(/\A[^=]*[^=\s][^=]*=\s*\S+\z/) }
      when :codes then "must be codes separated by spaces" if value.include?(",")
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
    # Blank until the website is set, as pages use it in their wording.
    def website_host = website && URI(website).host.to_s.delete_prefix("www.")
    def contact_email = self[:contact_email]
    def sender_email = self[:sender_email]
    def reply_to_email = self[:reply_to_email] || sender_email
    def back_office_emails = self[:back_office_emails].to_s.split(",").map(&:strip).reject(&:empty?)
    def postal_address_lines = self[:postal_address].to_s.lines.map(&:strip).reject(&:empty?)
    def phone = self[:phone]
    def tax_name = self[:tax_name]
    def bank_account = self[:bank_account]
    def payment_provider = self[:payment_provider]
    # Whether members pay on the website, and whether they need approval first.
    def take_payments? = self[:take_payments?] == "true"
    def approval? = self[:new_members_need_approval?] == "true"
    def rules_path = self[:rules_path]
    def marketplace_listing_path = self[:marketplace_listing_path]

    # The direct-credit line (membership.direct_credit_note) with the bank
    # account and member number label filled in; nil without an account.
    def direct_credit_line
      return unless bank_account

      self[:direct_credit_note].gsub("%{account}", bank_account).gsub("%{member_id_label}", member_id_label)
    end

    # The notes printed for a member's special cases (membership.print_notes),
    # in the setting's order.
    def print_notes_for(special_cases)
      cases = special_cases.to_s.split
      self[:print_notes].to_s.lines.map(&:strip).reject(&:empty?).filter_map do |line|
        code, note = line.split("=", 2).map(&:strip)
        note if cases.include?(code)
      end
    end
    def fax = self[:fax]
    def tax_label = self[:tax_label]
    def tax_number = self[:tax_number]
    def charity_statement = self[:charity_statement]
    def logo_url = self[:logo_url]
    def currency = self[:currency]
    def member_id_label = self[:member_id_label]
    def placeholder_email_domain = self[:placeholder_email_domain]
    def after_signup_path = self[:after_signup_path]
    def help_path = self[:help_path]
    def subscription_form_path = self[:subscription_form_path]

    # The first day whose orders are sent to Xero, or nil for every order.
    def xero_invoices_since = self[:"xero.invoices_since"]&.then { Date.iso8601(_1) }

    # How payments recorded in Xero were made, by the account they went
    # into. The old code had one organisation's accounts written in; every
    # other account counted as Credit Card, as it still does.
    def xero_payment_methods
      by_account_code = self[:"xero.payment_methods"].to_s.lines.map(&:strip).reject(&:empty?).to_h do |line|
        line.split("=", 2).map(&:strip)
      end
      Xero::PaymentMethods.new(by_account_code:)
    end

    # "Name <address>", for an email's From line.
    def sender = "#{short_name} <#{sender_email}>"

    # The surcharge rate as a fraction, as Surcharge takes it: 2.3 is 0.023.
    def surcharge_rate = BigDecimal(self[:surcharge_percent]) / 100

    # The card surcharge for online payments, or nil if there's none.
    def surcharge
      return if surcharge_rate.zero?
      Surcharge.new(rate: surcharge_rate, account_code: self[:surcharge_account_code],
                    description: I18n.t("radiant_membership_manager.surcharge.line"))
    end

    # The surcharge as a percentage for member-facing text, such as 1.5.
    def surcharge_percent = BigDecimal(self[:surcharge_percent]).to_s("F").delete_suffix(".0")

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
    def main_group? = feature?(:main_group)
    def main_group_label = self[:main_group_label]

    # The settings for SubscriptionGroups. Nil without a members group.
    def subscription_groups_settings
      return unless members_group_id
      { members_group_id:, main_group: main_group?, tracking_category: self[:"subscription_groups.tracking_category"] }
    end

    # What a reader's special cases (as entered, codes separated by
    # spaces) mean for pricing, for PriceCalculator#quote.
    def pricing_for(special_cases)
      cases = special_cases.to_s.split
      %i[life_member main_group_levy_waived group_levies_waived complimentary_magazine].to_h do |rule|
        [rule, self[:"pricing.#{rule}_codes"].to_s.split.intersect?(cases)]
      end
    end
    def magazine? = feature?(:magazine)

    # The reports' extra yes/no columns: heading => group id.
    def report_group_columns = named_groups(:"reports.group_columns")

    # The roles secretaries give on the group admin pages: home page
    # field (without _reader_id) => role group id, such as
    # "president" => 216, or nil for a role with no reader group.
    def group_roles
      self[:group_roles].to_s.lines.map(&:strip).reject(&:empty?).to_h do |line|
        field, group_id = line.split("=", 2).map(&:strip)
        [field, group_id && Integer(group_id, 10)]
      end
    end

    # The secretaries' reader group. Nil if not set, for an organisation
    # whose groups have none (Dean, 27 December 2026).
    def secretary_group_id = group_id(:secretary_group_id)

    # The parent groups: every group below each is a member role or a
    # subscription group. Every member is in the members group itself.
    # Nil if not set.
    def roles_group_id = group_id(:roles_group_id)
    def members_group_id = group_id(:members_group_id)

    # The newsletter group, which readers opt in to, and the group for
    # registered readers who aren't members. Nil if not set.
    def newsletter_group_id = group_id(:newsletter_group_id)
    def non_members_group_id = group_id(:non_members_group_id)

    # The status groups, outside the members group. Nil if not set.
    def past_members_group_id = group_id(:past_members_group_id)
    def non_renewed_members_group_id = group_id(:non_renewed_members_group_id)
    def resigned_group_id = group_id(:resigned_group_id)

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
        contact_email: contact_email.to_s, tax_label: tax_label.to_s, tax_number: tax_number.to_s, surcharge_percent:,
        tax_name: tax_name.to_s }
    end

    private

    def present(value) = value.nil? || value.empty? ? nil : value
  end
end
