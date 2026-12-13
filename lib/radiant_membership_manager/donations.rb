module RadiantMembershipManager
  # Contributions to the organisation's fund, when it switches donations on
  # (membership.features.donations?), with a receipt for those given as
  # donations. Ported from NZFFA's research fund.
  #
  # A member adds a contribution of any amount to a subscription, and can
  # ask for it to be treated as a donation. The contribution is charged
  # as entered: it isn't scaled by the part of the year, waived or refunded.
  class Donations
    class Invalid < Levels::Invalid; end

    attr_reader :fund_name, :account_code, :signatory_lines, :signature_url

    def self.errors(fund_name:, account_code:, **)
      problems = []
      problems << ["membership.donations.fund_name", "can't be blank when donations are on"] if fund_name.to_s.strip.empty?
      problems << ["membership.donations.account_code", "can't be blank when donations are on"] if account_code.to_s.strip.empty?
      problems
    end

    # signatory: the lines under the signature, such as the treasurer's
    # name, their title, and the organisation.
    def initialize(fund_name:, account_code:, signatory: nil, signature_url: nil)
      problems = self.class.errors(fund_name:, account_code:)
      raise Invalid, problems if problems.any?
      @fund_name = fund_name.strip
      @account_code = account_code.strip
      @signatory_lines = signatory.to_s.lines.map(&:strip).reject(&:empty?).freeze
      @signature_url = signature_url.to_s.strip.empty? ? nil : signature_url.strip
    end

    # The fund's name mid-sentence: "Research Fund" reads "Research fund".
    def fund_name_in_sentence = fund_name[0] + fund_name[1..].downcase

    # The order line for a contribution, or nil for none.
    def line(amount)
      return if amount.nil?
      amount = RadiantMembershipManager.amount(amount)
      raise PriceCalculator::InvalidChoice, "a contribution can't be less than 0" if amount.negative?
      Line.new(kind: :extra, key: "contribution", unit_amount: amount, refundable: false, account_codes: { current: account_code },
               description: I18n.t("radiant_membership_manager.donations.invoice_line", fund_name_in_sentence:))
    end

    # A receipt is sent for any donation over 0. (The old check compared
    # the amount's whole dollars with 0, so under a dollar got none.)
    def receipt?(amount:, donation:)
      donation && !amount.nil? && amount.positive?
    end

    # The receipt for a paid order, or nil when none is due. This is the
    # only way the engine builds one, whichever way the order was paid
    # (online, marked paid by an admin, or created already paid), so every
    # way goes through the same check. (The old admin screen for creating
    # an order sent a receipt for every paid order it created, donation
    # or not, because it skipped the check.)
    def receipt_for(organisation:, amount:, donation:, name:, address_lines:, email:, paid_on:)
      return unless receipt?(amount:, donation:)
      DonationReceipt.new(organisation:, donations: self, name:, address_lines:, email:, amount:, paid_on:)
    end
  end

  # The receipt emailed when a donation is paid, as NZFFA's
  # BackOfficeMailer#donation_receipt_to_member sent it: from and copied to
  # the organisation's contact address, with its letterhead, the member's
  # name and postal address, the donation, the signature, and the charity
  # statement. The engine's mailer renders it. Build one with
  # Donations#receipt_for, which checks a receipt is due. address_lines
  # are the lines of the reader's postal address as the reader extension
  # formats it (the old receipt printed Reader#postal_address, a Snail
  # address).
  class DonationReceipt
    attr_reader :organisation, :donations, :name, :address_lines, :email, :amount, :paid_on

    def initialize(organisation:, donations:, name:, address_lines:, email:, amount:, paid_on:)
      @organisation, @donations = organisation, donations
      @name, @address_lines, @email = name, address_lines.compact.map(&:to_s).reject(&:empty?), email
      @amount, @paid_on = amount, paid_on
    end

    def to = [email]
    def from = organisation.contact_email
    def cc = [organisation.contact_email].compact
    def subject = t(:subject)
    def heading = t(:heading)
    def logo_url = organisation.logo_url
    def recipient_lines = [name, *address_lines]

    # The organisation's letterhead: its name, postal address, and contact
    # and tax details, each in its own block of lines.
    def letterhead
      o = organisation
      contact = [(t(:phone, phone: o.phone) if o.phone), (t(:fax, fax: o.fax) if o.fax), o.contact_email,
                 o.website.sub(%r{\Ahttps?://}, "").chomp("/"),
                 (I18n.t("radiant_membership_manager.receipt.tax_number", **o.interpolations) if o.tax_number)].compact
      { name: o.name, address: o.postal_address_lines, contact: }
    end

    # The amount in dollars and cents. (The old receipt showed whole
    # dollars followed by ".00", so $25.50 read "$ 25.00".)
    def acknowledgement
      t(:acknowledgement, amount: format("%.2f", RadiantMembershipManager.amount(amount)), date: paid_on.strftime("%d %b %Y"))
    end

    def signature_url = donations.signature_url
    def signatory_lines = donations.signatory_lines
    def charity_statement = organisation.charity_statement

    private

    def t(key, **values)
      I18n.t("radiant_membership_manager.donations.receipt.#{key}",
             **organisation.interpolations, fund_name: donations.fund_name,
             fund_name_in_sentence: donations.fund_name_in_sentence, fund_name_lowercase: donations.fund_name.downcase, **values)
    end
  end
end
