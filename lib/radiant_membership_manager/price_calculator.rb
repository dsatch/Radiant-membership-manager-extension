module RadiantMembershipManager
  # Prices a subscription: one level, the add-ons, and any products, each
  # fee scaled by how much of a year the term counts as.
  class PriceCalculator
    class InvalidChoice < Error; end

    attr_reader :fees, :proration, :magazine, :default_level

    # magazine: the organisation's Magazine, if it has one. default_level:
    # the level members get without choosing, when there's only one.
    def initialize(fees:, proration: Proration::Quarterly.new, magazine: nil, default_level: nil)
      @fees = fees.to_h { |fee| [fee.key, fee] }
      raise ArgumentError, "fee keys must be unique" if @fees.size != fees.size
      @proration = proration
      @magazine = magazine
      @default_level = default_level
    end

    def levels = fees.values.select(&:level?)
    def optional_add_ons = fees.values.select { |fee| fee.add_on? && !fee.required }
    def required_add_ons = fees.values.select { |fee| fee.add_on? && fee.required }

    # level: a level's key (or none, when there's one level). add_ons: keys
    # of optional add-ons the member chose. products: { product => quantity }.
    # magazine: a Magazine::Choice, or nil. magazine_only: a subscription to
    # the magazine alone, with no level or add-ons, if the organisation
    # offers that. complimentary_magazine: a reader who gets it free.
    def quote(term:, level: nil, add_ons: [], life_member: false, products: {},
              magazine: nil, magazine_only: false, complimentary_magazine: false)
      years = proration.years(term.begins_on, term.expires_on)
      draft = OrderDraft.new
      if magazine_only
        raise InvalidChoice, "the magazine isn't offered on its own" unless self.magazine&.without_membership?
        raise InvalidChoice, "a magazine-only subscription has no level or add-ons" if level || add_ons.any?
      else
        draft.add(fee_line(find_level(level || default_level), years, life_member))
        (required_add_ons + find_add_ons(add_ons)).each do |fee|
          draft.add(fee_line(fee, years, life_member))
        end
      end
      if self.magazine
        self.magazine.lines(years:, member: !magazine_only, choice: magazine, life_member:,
                            complimentary: complimentary_magazine).each { |line| draft.add(line) }
      elsif magazine || magazine_only
        raise InvalidChoice, "there's no magazine"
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

