module RadiantMembershipManager
  # Prices a subscription: one level, the add-ons, and any products, each
  # fee scaled by how much of a year the term counts as.
  class PriceCalculator
    class InvalidChoice < Error; end

    attr_reader :fees, :proration

    def initialize(fees:, proration: Proration::Quarterly.new)
      @fees = fees.to_h { |fee| [fee.key, fee] }
      raise ArgumentError, "fee keys must be unique" if @fees.size != fees.size
      @proration = proration
    end

    def levels = fees.values.select(&:level?)
    def optional_add_ons = fees.values.select { |fee| fee.add_on? && !fee.required }
    def required_add_ons = fees.values.select { |fee| fee.add_on? && fee.required }

    # level: a level's key. add_ons: keys of optional add-ons the member
    # chose. products: { product => quantity }.
    def quote(term:, level:, add_ons: [], life_member: false, products: {})
      years = proration.years(term.begins_on, term.expires_on)
      draft = OrderDraft.new
      draft.add(fee_line(find_level(level), years, life_member))
      (required_add_ons + find_add_ons(add_ons)).each do |fee|
        draft.add(fee_line(fee, years, life_member))
      end
      products.each do |product, quantity|
        quantity = Integer(quantity)
        next if quantity <= 0
        draft.add(Line.new(kind: :product, key: product.id, description: product.name, quantity:,
                           unit_amount: product.price, account_codes: { current: product.account_code }))
      end
      draft
    end

    private

    def fee_line(fee, years, life_member)
      amount = life_member && fee.waived_for_life_members ? 0 : fee.annual_price * years
      Line.new(kind: fee.kind, key: fee.key, description: fee.name, unit_amount: amount,
               account_codes: fee.account_codes, refundable: true)
    end

    def find_level(key)
      fee = fees[key.to_s]
      raise InvalidChoice, "#{key.inspect} is not a membership level" unless fee&.level?
      fee
    end

    def find_add_ons(keys)
      keys.map(&:to_s).uniq.map do |key|
        fee = fees[key]
        raise InvalidChoice, "#{key.inspect} is not an optional add-on" unless fee&.add_on? && !fee.required
        fee
      end
    end
  end
end

