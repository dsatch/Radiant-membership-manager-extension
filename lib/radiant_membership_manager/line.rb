module RadiantMembershipManager
  LINE_KINDS = %i[level add_on product surcharge extra].freeze

  # One line of an order. Amounts are positive for charges and negative for
  # refunds. Refundable lines (levels and add-ons) are credited back, for the
  # unused part of the term, when a member upgrades.
  Line = Data.define(:kind, :key, :description, :quantity, :unit_amount, :account_codes, :refundable, :tracking) do
    def initialize(kind:, key:, description:, unit_amount:, quantity: 1, account_codes: {}, refundable: false, tracking: [])
      kind = kind.to_sym
      raise ArgumentError, "kind must be one of #{LINE_KINDS.join(', ')}" unless LINE_KINDS.include?(kind)
      super(kind:, key: key.to_s, description:, quantity: Integer(quantity),
            unit_amount: RadiantMembershipManager.amount(unit_amount),
            account_codes: account_codes.transform_keys(&:to_sym).freeze, refundable:, tracking: tracking.freeze)
    end

    def amount
      unit_amount * quantity
    end

    def refund? = amount.negative?

    # The opposite of this line, for the given share of it.
    def refund(fraction)
      with(unit_amount: -RadiantMembershipManager.amount(amount * fraction), quantity: 1, refundable: false)
    end

    def cancels?(other)
      kind == other.kind && key == other.key && amount == -other.amount
    end

    # Which Xero account this line goes to.
    def account_code(advance:)
      codes = account_codes
      advance ? (codes[:advance] || codes[:current]) : codes[:current]
    end
  end
end
