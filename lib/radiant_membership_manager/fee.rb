module RadiantMembershipManager
  FEE_KINDS = %i[level add_on].freeze

  # Something a subscription is charged for each year, with the Xero
  # accounts its money goes to.
  #
  # A member chooses exactly one level (Specialty Timbers' small, medium
  # and large business sizes, say). Add-ons are extra: optional ones the
  # member ticks (a marketplace listing), required ones everyone pays (an
  # admin levy). A required add-on can be waived for life members.
  #
  # account_codes: { current: "4-1400", advance: "2-3350" }. Advance is for
  # subscriptions paid ahead into the next financial year.
  Fee = Data.define(:key, :name, :annual_price, :account_codes, :kind, :required, :waived_for_life_members) do
    def initialize(key:, name:, annual_price:, account_codes: {}, kind: :level, required: false, waived_for_life_members: false)
      kind = kind.to_sym
      raise ArgumentError, "kind must be one of #{FEE_KINDS.join(', ')}" unless FEE_KINDS.include?(kind)
      raise ArgumentError, "a level can't be required; members choose one" if kind == :level && required
      super(key: key.to_s, name: name, annual_price: RadiantMembershipManager.amount(annual_price),
            account_codes: account_codes.transform_keys(&:to_sym).freeze, kind:, required:, waived_for_life_members:)
    end

    def level? = kind == :level
    def add_on? = kind == :add_on
  end
end
