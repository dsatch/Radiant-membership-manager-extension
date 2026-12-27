module RadiantMembershipManager
  # Prices a subscription: one level, the add-ons, and any products, each
  # fee scaled by how much of a year the term counts as.
  class PriceCalculator
    class InvalidChoice < Error; end

    attr_reader :fees, :proration, :magazine, :subscription_groups, :donations, :default_level

    # magazine: the organisation's Magazine, if it has one.
    # subscription_groups: its SubscriptionGroups, if it has any. default_level: the level members get
    # without choosing, when there's only one.
    def initialize(fees:, proration: Proration::Quarterly.new, magazine: nil, subscription_groups: nil, donations: nil, default_level: nil)
      @fees = fees.to_h { |fee| [fee.key, fee] }
      raise ArgumentError, "fee keys must be unique" if @fees.size != fees.size
      @proration = proration
      @magazine = magazine
      @subscription_groups = subscription_groups
      @donations = donations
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
    # contribution: an amount for the organisation's fund, when it takes
    # them, or nil. main_group: the id of the member's main group, when the
    # organisation has main groups; groups: the ids of their other
    # subscription groups. base_subscription_free, main_group_levy_waived and
    # group_levies_waived: what their special cases make free (SpecialCase.pricing).
    def quote(term:, level: nil, add_ons: [], base_subscription_free: false, products: {},
              magazine: nil, magazine_only: false, complimentary_magazine: false,
              main_group: nil, groups: [], main_group_levy_waived: false, group_levies_waived: false, contribution: nil)
      years = proration.years(term.begins_on, term.expires_on)
      draft = OrderDraft.new
      if magazine_only
        raise InvalidChoice, "the magazine isn't offered on its own" unless self.magazine&.without_membership?
        raise InvalidChoice, "a magazine-only subscription has no level or add-ons" if level || add_ons.any?
      else
        draft.add(fee_line(find_level(level || default_level), years, base_subscription_free))
        (required_add_ons + find_add_ons(add_ons)).each do |fee|
          line = fee_line(fee, years, base_subscription_free)
          line = subscription_groups.admin_levy_line(line, main_group) if subscription_groups && fee.key == subscription_groups.admin_levy
          draft.add(line)
        end
      end
      if subscription_groups && !magazine_only
        subscription_groups.lines(years:, main: main_group, groups:, main_group_levy_waived:, group_levies_waived:)
                           .each { |line| draft.add(line) }
      elsif main_group || groups.any?
        raise InvalidChoice, "there are no subscription groups"
      end
      if self.donations
        line = self.donations.line(contribution)
        draft.add(line) if line
      elsif contribution
        raise InvalidChoice, "contributions aren't taken"
      end
      if self.magazine
        self.magazine.lines(years:, member: !magazine_only, choice: magazine,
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

    def fee_line(fee, years, base_subscription_free)
      amount = base_subscription_free && fee.waived_for_life_members ? 0 : fee.annual_price * years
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

