module RadiantMembershipManager
  # A card fee added to orders paid online. The rate is a fraction, so
  # 0.023 is 2.3%, which is what NZFFA and Specialty Timbers charge.
  class Surcharge
    attr_reader :rate, :account_code, :description

    def initialize(rate:, account_code:, description: "Credit card surcharge")
      @rate = BigDecimal(rate.to_s)
      raise ArgumentError, "rate must be between 0 and 1" unless (0..1).cover?(@rate)
      @account_code = account_code
      @description = description
    end

    # The surcharge on what the draft costs so far, or nil if there is none.
    def line_for(draft)
      amount = RadiantMembershipManager.amount(draft.total * rate)
      return if amount.zero?
      Line.new(kind: :surcharge, key: "surcharge", description:, unit_amount: amount,
               account_codes: { current: account_code })
    end

    def apply(draft)
      line = line_for(draft)
      draft.add(line) if line
      draft
    end
  end
end
