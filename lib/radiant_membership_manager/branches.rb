module RadiantMembershipManager
  BRANCH_KINDS = %i[branch action_group].freeze

  # A branch or action group, when the organisation switches branches on
  # (membership.features.branches?): a yearly levy, Xero accounts for the
  # levy and for the admin levy of members whose main branch it is, and the
  # reader group its members join.
  Branch = Data.define(:key, :name, :kind, :annual_levy, :current_account_code, :advance_account_code,
                       :admin_current_account_code, :admin_advance_account_code, :group_id, :position, :active) do
    def initialize(key:, name:, kind: :branch, annual_levy: 0, current_account_code: nil, advance_account_code: nil,
                   admin_current_account_code: nil, admin_advance_account_code: nil, group_id: nil, position: 0, active: true)
      super(key: key.to_s, name: name.to_s, kind: kind.to_sym, annual_levy:, current_account_code:, advance_account_code:,
            admin_current_account_code:, admin_advance_account_code:, group_id:, position: Integer(position), active:)
    end

    def branch? = kind == :branch
    def action_group? = kind == :action_group
    def levy_account_codes = codes(current_account_code, advance_account_code)
    def admin_account_codes = codes(admin_current_account_code, admin_advance_account_code)

    private

    def codes(current, advance) = { current:, advance: }.reject { |_, c| c.to_s.strip.empty? }
  end

  # The organisation's branches and action groups.
  #
  # A member may belong to any number of each, with one main branch. Each
  # one's levy is charged; the main branch's is free for life members and
  # paid branch life members (life_member and paid_branch_life_member in
  # PriceCalculator#quote), and action group levies are never waived. The
  # admin levy goes to the main branch's admin accounts. Xero tracking
  # names the branch on branch and admin levy lines, and the action group
  # on its lines, in the tracking categories the organisation uses.
  class Branches
    include Enumerable

    class Invalid < Levels::Invalid; end

    attr_reader :admin_levy, :tracking_category, :action_group_tracking_category

    def self.errors(branches)
      problems = []
      keys = branches.map(&:key)
      keys.select { |key| keys.count(key) > 1 }.uniq.each { |key| problems << [key, "is used by more than one branch or action group"] }
      branches.each do |b|
        problems << [b.key, "must be lower-case letters, digits, - and _"] unless b.key.match?(Levels::KEY)
        problems << [b.key, "needs a name"] if b.name.strip.empty?
        problems << [b.key, "must be a branch or an action group"] unless BRANCH_KINDS.include?(b.kind)
        price = begin
          BigDecimal(b.annual_levy.to_s)
        rescue ArgumentError, TypeError
          nil
        end
        problems << [b.key, "needs a levy of 0 or more"] if price.nil? || price.negative?
        problems << [b.key, "needs a Xero account code for its levy"] if b.current_account_code.to_s.strip.empty?
      end
      problems
    end

    # admin_levy: the key of the add-on that goes to the main branch's
    # admin accounts.
    def initialize(branches, admin_levy: "admin", tracking_category: "Branch", action_group_tracking_category: "Sub Group")
      problems = self.class.errors(branches)
      raise Invalid, problems if problems.any?
      @branches = branches.sort_by { |b| [b.position, b.key] }.freeze
      @admin_levy = admin_levy.to_s
      @tracking_category = tracking_category
      @action_group_tracking_category = action_group_tracking_category
    end

    def each(&) = @branches.each(&)
    def offered = @branches.select(&:active)
    def offered_branches = offered.select(&:branch?)
    def offered_action_groups = offered.select(&:action_group?)
    def group_ids = @branches.filter_map(&:group_id)

    # The levy lines: each branch the member belongs to, main branch first,
    # then each action group.
    def lines(years:, main: nil, branches: [], action_groups: [], life_member: false, paid_branch_life_member: false)
      main = main && find_offered(main, :branch, :action_group)
      chosen = branches.map { |key| find_offered(key, :branch) }
      chosen = ([main] + chosen).compact.select(&:branch?).uniq if main
      groups = action_groups.map { |key| find_offered(key, :action_group) }.uniq
      groups = ([main] + groups).uniq if main&.action_group?
      lines = chosen.map do |b|
        free = b == main && (life_member || paid_branch_life_member)
        levy_line("branch-#{b.key}", "Branch levy - #{b.name}", free ? 0 : RadiantMembershipManager.amount(b.annual_levy) * years, b, tracking_category)
      end
      lines + groups.map do |g|
        free = g == main && (life_member || paid_branch_life_member)
        levy_line("action_group-#{g.key}", "Action group levy - #{g.name}", free ? 0 : RadiantMembershipManager.amount(g.annual_levy) * years, g,
                  action_group_tracking_category)
      end
    end

    # The admin levy line, sent to the main branch's admin accounts.
    def admin_levy_line(line, main)
      return line unless main
      b = find_offered(main, :branch, :action_group)
      line.with(account_codes: b.admin_account_codes.freeze, tracking: [[tracking_category, b.name]].freeze)
    end

    private

    def find_offered(key, *kinds)
      offered.find { |b| b.key == key.to_s && kinds.include?(b.kind) } ||
        raise(PriceCalculator::InvalidChoice, "#{key.inspect} is not a #{kinds.join(' or ').tr('_', ' ')}")
    end

    def levy_line(key, description, amount, branch, category)
      Line.new(kind: :add_on, key:, description:, unit_amount: amount, account_codes: branch.levy_account_codes,
               refundable: true, tracking: [[category, branch.name]])
    end
  end
end
