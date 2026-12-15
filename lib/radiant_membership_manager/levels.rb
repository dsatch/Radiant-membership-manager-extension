module RadiantMembershipManager
  # A membership level or add-on as admins will manage it: one record each,
  # replacing the levies written into settings and code (NZFFA's forest
  # sizes, Specialty Timbers' business sizes, the admin levy). Each has
  # its own price and Xero account codes.
  #
  # The description says who the level is for, such as "Forest of 11 to
  # 40 hectares" or "Business with 6 to 20 staff", on the membership form.
  #
  # A level that's no longer offered is made inactive rather than deleted,
  # so subscriptions already on it still make sense; new subscriptions can
  # only choose active ones.
  Level = Data.define(:key, :name, :description, :annual_price, :current_account_code, :advance_account_code,
                      :kind, :required, :waived_for_life_members, :position, :active) do
    def initialize(key:, name:, annual_price:, description: nil, current_account_code: nil, advance_account_code: nil,
                   kind: :level, required: false, waived_for_life_members: false, position: 0, active: true)
      super(key: key.to_s, name: name.to_s, description:, annual_price:, current_account_code:, advance_account_code:,
            kind: kind.to_sym, required:, waived_for_life_members:, position: Integer(position), active:)
    end

    def level? = kind == :level
    def add_on? = kind == :add_on

    def to_fee
      codes = { current: current_account_code, advance: advance_account_code }.reject { |_, code| code.to_s.strip.empty? }
      Fee.new(key:, name:, annual_price:, account_codes: codes, kind:, required:, waived_for_life_members:)
    end
  end

  # A set of levels and add-ons, checked as a whole. Unless the
  # organisation switches membership levels on (membership.features.levels?),
  # there's one level on offer, and members aren't asked to choose.
  class Levels
    include Enumerable

    KEY = /\A[a-z0-9][a-z0-9_-]*\z/

    class Invalid < Error
      attr_reader :errors
      def initialize(errors)
        @errors = errors
        super(errors.map { |key, message| "#{key}: #{message}" }.join("; "))
      end
    end

    # The problems with a set of levels, as [key, message] pairs.
    def self.errors(levels, multiple_levels: false)
      problems = []
      keys = levels.map(&:key)
      keys.select { |key| keys.count(key) > 1 }.uniq.each { |key| problems << [key, "is used by more than one level or add-on"] }
      levels.each do |level|
        problems << [level.key, "must be lower-case letters, digits, - and _"] unless level.key.match?(KEY)
        problems << [level.key, "needs a name"] if level.name.strip.empty?
        problems << [level.key, "must be a level or an add-on"] unless FEE_KINDS.include?(level.kind)
        price = begin
          BigDecimal(level.annual_price.to_s)
        rescue ArgumentError, TypeError
          nil
        end
        problems << [level.key, "needs a price of 0 or more"] if price.nil? || price.negative?
        problems << [level.key, "needs a Xero account code"] if level.current_account_code.to_s.strip.empty?
        problems << [level.key, "can't be required; members choose one level"] if level.level? && level.required
      end
      offered = levels.count { |level| level.level? && level.active }
      problems << ["levels", "at least one level must be offered"] if offered.zero?
      problems << ["levels", "only one level can be offered unless membership levels are switched on"] if offered > 1 && !multiple_levels
      problems
    end

    attr_reader :magazine, :subscription_groups, :donations

    # magazine: a Magazine, and subscription_groups: SubscriptionGroups,
    # when the organisation has them.
    def initialize(levels, multiple_levels: false, magazine: nil, subscription_groups: nil, donations: nil)
      problems = self.class.errors(levels, multiple_levels:)
      raise Invalid, problems if problems.any?
      @multiple_levels = multiple_levels
      @magazine = magazine
      @subscription_groups = subscription_groups
      @donations = donations
      @levels = levels.sort_by { |level| [level.position, level.key] }.freeze
    end

    def each(&) = @levels.each(&)
    def find(key) = @levels.find { |level| level.key == key.to_s }

    def multiple_levels? = @multiple_levels

    # What a new subscription can choose from, in position order.
    def offered = @levels.select(&:active)
    def offered_levels = offered.select(&:level?)
    def offered_add_ons = offered.select(&:add_on?)

    # Prices new subscriptions from the levels and add-ons on offer.
    def calculator(proration: Proration::Quarterly.new)
      PriceCalculator.new(fees: offered.map(&:to_fee), proration:, magazine:, subscription_groups:, donations:,
                          default_level: (offered_levels.first.key unless multiple_levels?))
    end
  end
end
