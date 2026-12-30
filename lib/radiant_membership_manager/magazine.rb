module RadiantMembershipManager
  # A delivery tier of the magazine, such as New Zealand, Australia or the
  # rest of the world, with its yearly price per copy, account codes, and
  # the reader group its subscribers join (NZFFA's old tgm groups).
  # tax_free: no tax is charged on it (NZFFA's overseas deliveries), so a
  # printed total isn't called tax-inclusive.
  MagazineTier = Data.define(:key, :name, :price_per_copy, :current_account_code, :advance_account_code,
                             :group_id, :position, :active, :tax_free) do
    def initialize(key:, name:, price_per_copy: nil, current_account_code: nil, advance_account_code: nil,
                   group_id: nil, position: 0, active: true, tax_free: false)
      super(key: key.to_s, name: name.to_s, price_per_copy:, current_account_code:, advance_account_code:,
            group_id:, position: Integer(position), active:, tax_free:)
    end

    def account_codes = { current: current_account_code, advance: advance_account_code }.reject { |_, c| c.to_s.strip.empty? }
  end

  # The organisation's magazine, when it has one (membership.features.magazine?).
  #
  # How members pay is the organisation's choice (member_pricing):
  #   :flat      one copy at the members' yearly price, wherever they live
  #   :tier      they choose a delivery tier and a number of copies
  #   :optional  as :tier, but only if they want the magazine
  # Readers with a special case that makes it free pay nothing for it.
  #
  # An electronic one (Dean, 31 December 2026) has no delivery tiers: it's
  # a single edition at the members' price, for everyone (:flat, and :tier,
  # which has nothing left to choose) or whoever wants it (:optional). A
  # choice made while it was posted counts as choosing it.
  #
  # With without_membership, people can also subscribe to the magazine
  # alone: no level, no add-ons such as the admin levy, priced by tier.
  class Magazine
    PRICING = %i[flat tier optional].freeze
    KEY = Levels::KEY
    # The electronic edition's key, where a delivery tier's would be.
    ELECTRONIC = "electronic".freeze

    # The tiers a new organisation starts with, to fill in.
    def self.default_tiers
      [["new_zealand", "New Zealand"], ["australia", "Australia"], ["rest_of_world", "Rest of world"]]
        .each_with_index.map { |(key, name), position| MagazineTier.new(key:, name:, position:) }
    end

    # A subscriber's choice: a tier's key and a number of copies.
    Choice = Data.define(:tier, :copies) do
      def initialize(tier:, copies: 1)
        super(tier: tier.to_s, copies: Integer(copies))
      end
    end

    class Invalid < Levels::Invalid; end

    attr_reader :name, :tiers, :member_pricing, :member_price, :member_account_codes

    def self.errors(name:, tiers:, member_pricing: :flat, member_price: nil, member_account_codes: {}, without_membership: false,
                    electronic: false, **)
      problems = []
      problems << ["magazine", "needs a name"] if name.to_s.strip.empty?
      problems << ["magazine", "members' pricing must be one of #{PRICING.join(', ')}"] unless PRICING.include?(member_pricing.to_sym)
      if electronic || member_pricing.to_sym == :flat
        problems << ["magazine", "needs the members' price"] unless price?(member_price)
        problems << ["magazine", "needs an account code for the members' price"] if member_account_codes[:current].to_s.strip.empty?
      end
      keys = tiers.map(&:key)
      keys.select { |key| keys.count(key) > 1 }.uniq.each { |key| problems << [key, "is used by more than one tier"] }
      priced = !electronic && (member_pricing.to_sym != :flat || without_membership)
      tiers.each do |tier|
        problems << [tier.key, "must be lower-case letters, digits, - and _"] unless tier.key.match?(KEY)
        problems << [tier.key, "needs a name"] if tier.name.strip.empty?
        next unless priced && tier.active
        problems << [tier.key, "needs a price per copy of 0 or more"] unless price?(tier.price_per_copy)
        problems << [tier.key, "needs an account code"] if tier.current_account_code.to_s.strip.empty?
      end
      problems << ["magazine", "at least one delivery tier must be offered"] unless electronic || tiers.any?(&:active)
      problems
    end

    def self.price?(value)
      !value.to_s.strip.empty? && BigDecimal(value.to_s) >= 0
    rescue ArgumentError
      false
    end
    private_class_method :price?

    def initialize(name:, tiers: self.class.default_tiers, member_pricing: :flat, member_price: nil, member_account_codes: {},
                   without_membership: false, electronic: false, group_id: nil)
      member_pricing = member_pricing.to_sym
      problems = self.class.errors(name:, tiers:, member_pricing:, member_price:, member_account_codes:, without_membership:, electronic:)
      raise Invalid, problems if problems.any?
      @name = name
      @tiers = tiers.sort_by { |t| [t.position, t.key] }.freeze
      @member_pricing = electronic && member_pricing == :tier ? :flat : member_pricing
      @member_price = member_price && RadiantMembershipManager.amount(member_price)
      @member_account_codes = member_account_codes.transform_keys(&:to_sym).freeze
      @without_membership = without_membership
      @group_id = group_id
      @edition = electronic ? edition : nil
    end

    def without_membership? = @without_membership
    def electronic? = !@edition.nil?
    def offered_tiers = electronic? ? [@edition] : tiers.select(&:active)

    # The choice of a member who's asked nothing, as every member gets the
    # electronic edition. Nil where there's something to choose.
    def for_every_member = (Choice.new(tier: ELECTRONIC) if electronic? && member_pricing == :flat)

    # What a subscription's choice is now: its delivery tier, or the
    # electronic edition whatever was chosen. Nil for none.
    def tier_for(key) = key.to_s.empty? ? nil : @edition || tiers.find { _1.key == key.to_s }

    # The reader groups the magazine's subscribers join, what the old code
    # called the tgm groups. The electronic edition's and the tiers' both,
    # so changing from one to the other takes people out of the old ones.
    def magazine_group_ids = [*tiers.filter_map(&:group_id), *@group_id].uniq

    # The order lines for a subscription's magazine. member: whether it has
    # a membership level; choice: a Choice, or nil.
    def lines(years:, member:, choice:, complimentary: false)
      choice = Choice.new(tier: ELECTRONIC) if choice && electronic?
      if member && member_pricing == :flat
        raise PriceCalculator::InvalidChoice, "members get one copy of the #{name}" if choice && choice.copies != 1
        # A choice from when it was electronic says nothing about delivery.
        tier_check(choice) if choice && choice.tier != ELECTRONIC
        return [line("magazine", name, complimentary ? 0 : member_price * years, 1, member_account_codes)]
      end
      if choice.nil?
        return [] if member && member_pricing == :optional
        raise PriceCalculator::InvalidChoice, electronic? ? "choose the #{name}" : "choose where the #{name} is to be delivered"
      end
      tier = tier_check(choice)
      raise PriceCalculator::InvalidChoice, "choose at least one copy" unless choice.copies.positive?
      unit = complimentary ? 0 : RadiantMembershipManager.amount(tier.price_per_copy) * years
      [line("magazine-#{tier.key}", electronic? ? name : "#{name} - #{tier.name}", unit, choice.copies, tier.account_codes)]
    end

    private

    def edition
      MagazineTier.new(key: ELECTRONIC, name:, price_per_copy: member_price, group_id: @group_id,
                       current_account_code: member_account_codes[:current], advance_account_code: member_account_codes[:advance])
    end

    def tier_check(choice)
      offered_tiers.find { |t| t.key == choice.tier } ||
        raise(PriceCalculator::InvalidChoice, "#{choice.tier.inspect} is not a delivery tier of the #{name}")
    end

    def line(key, description, unit_amount, quantity, account_codes)
      Line.new(kind: :add_on, key:, description:, unit_amount:, quantity:, account_codes:, refundable: true)
    end
  end
end
