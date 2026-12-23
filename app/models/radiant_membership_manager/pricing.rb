module RadiantMembershipManager
  # The organisation's prices, from its settings and the stored levels,
  # subscription groups, magazine tiers and products: the PriceCalculator,
  # Upgrade and Surcharge the subscription pages quote and charge with.
  class Pricing
    # What a subscription's choices give PriceCalculator#quote.
    QUOTE_KEYS = %i[level add_ons magazine magazine_only main_group groups contribution].freeze

    # No surcharge: charges nothing, for an organisation without one.
    NO_SURCHARGE = Class.new do
      def line_for(_draft) = nil
      def apply(draft) = draft
    end.new

    attr_reader :organisation

    def initialize(organisation = RadiantMembershipManager.organisation)
      @organisation = organisation
    end

    # The reader groups, as the rules' tree, without the friends groups or
    # anything below them (GroupFriends).
    def tree
      @tree ||= begin
        friends, groups = RadiantReader::Group.all.partition(&:friends?)
        groups.reject! { |group| group.ancestor_ids.intersect?(friends.map(&:id)) }
        Groups.new(groups.map { Groups::Group.new(id: _1.id, name: _1.name, ancestry: _1.ancestry, position: _1.position.to_i) },
                   friends: friends.select(&:parent_id).to_h { [_1.parent_id, _1.id] })
      end
    end

    def magazine
      return @magazine if defined?(@magazine)

      settings = organisation.magazine_settings
      @magazine = settings && Magazine.new(**settings, tiers: MagazineTierRecord.order(:position, :id).map(&:to_rule))
    end

    def subscription_groups
      return @subscription_groups if defined?(@subscription_groups)

      settings = organisation.subscription_groups_settings&.compact
      @subscription_groups = settings && SubscriptionGroups.new(SubscriptionGroupRecord.all.map(&:to_rule), tree:, **settings,
                                                                 excluded_group_ids: magazine&.magazine_group_ids || [])
    end

    def donations
      return @donations if defined?(@donations)

      settings = organisation.donations_settings
      @donations = settings && Donations.new(**settings)
    end

    def levels
      @levels ||= Levels.new(LevelRecord.all.map(&:to_rule), multiple_levels: organisation.levels?, magazine:,
                                                               subscription_groups:, donations:)
    end

    def calculator = @calculator ||= levels.calculator
    def upgrade = Upgrade.new(calculator:)
    def surcharge = organisation.surcharge || NO_SURCHARGE

    # The products on offer, by id.
    def products = @products ||= ProductRecord.order(:id).map(&:to_rule).index_by(&:id)

    # The price of a subscription form for a reader. products: { product => quantity }.
    def quote(reader, form, products: {})
      calculator.quote(term: Term.new(begins_on: form.begins_on, expires_on: form.expires_on),
                       **form.choices.slice(*QUOTE_KEYS), **reader_pricing(reader), products:)
    end

    # The price of changing the reader's running subscription to the form.
    def upgrade_quote(reader, current, form, on:, products: {})
      upgrade.quote(current_lines: current.order.order_lines.map(&:to_rule), current_term: Term.new(begins_on: current.begins_on,
                                                                                                    expires_on: current.expires_on),
                    on:, term: Term.new(begins_on: form.begins_on, expires_on: form.expires_on),
                    **form.choices.slice(*QUOTE_KEYS), **reader_pricing(reader), products:)
    end

    # What the reader's special cases mean for their price.
    def reader_pricing(reader)
      p = organisation.pricing_for(reader&.special_cases)
      { life_member: p[:life_member], main_group_levy_waived: p[:main_group_levy_waived],
        group_levies_waived: p[:group_levies_waived], complimentary_magazine: p[:complimentary_magazine] }
    end
  end
end
