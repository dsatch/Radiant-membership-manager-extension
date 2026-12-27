module RadiantMembershipManager
  # A group a subscription can include, with its yearly levy and
  # accounts: for the levy, and for the admin levy of members whose main
  # group it is. NZFFA's branches, action groups and marketplace group are
  # all such groups.
  SubscriptionGroup = Data.define(:group_id, :annual_levy, :current_account_code, :advance_account_code,
                                  :admin_current_account_code, :admin_advance_account_code, :active) do
    def initialize(group_id:, annual_levy: 0, current_account_code: nil, advance_account_code: nil,
                   admin_current_account_code: nil, admin_advance_account_code: nil, active: true)
      super(group_id: Integer(group_id), annual_levy:, current_account_code:, advance_account_code:,
            admin_current_account_code:, admin_advance_account_code:, active:)
    end

    def levy_account_codes = codes(current_account_code, advance_account_code)
    def admin_account_codes = codes(admin_current_account_code, admin_advance_account_code)

    private

    def codes(current, advance) = { current:, advance: }.reject { |_, c| c.to_s.strip.empty? }
  end

  # The subscription groups: every group below the members group with no
  # groups below it (a group with groups below it is a heading), apart
  # from the magazine's groups, which the magazine prices. The
  # organisation names and arranges them as it likes, such as NZFFA's
  # Members > Branches > each branch, Members > Action groups > each
  # action group, and Members > its marketplace group.
  #
  # Each is priced the same way: its levy, for each year. When the
  # organisation has main groups (membership.features.main_group?), each
  # member chooses one of theirs: its levy is free for life members and
  # those whose main group's levy alone is waived, and the admin levy goes
  # to its admin accounts. Without main groups, no group's levy is free
  # except for those whose group levies are all waived. Invoice lines are
  # named from the tree, and tracked in one category in the accounts by group name.
  class SubscriptionGroups
    include Enumerable

    class Invalid < Levels::Invalid; end

    attr_reader :tree, :members_group_id, :main_group, :admin_levy, :tracking_category, :excluded_group_ids

    def self.errors(records, tree:, members_group_id:, excluded_group_ids: [])
      problems = []
      ids = records.map(&:group_id)
      ids.select { |id| ids.count(id) > 1 }.uniq.each { |id| problems << [id, "has more than one levy"] }
      joinable = joinable_groups(tree, members_group_id, excluded_group_ids).map(&:id)
      records.each do |r|
        problems << [r.group_id, "isn't a group below the members group with no groups below it"] unless joinable.include?(r.group_id)
        price = begin
          BigDecimal(r.annual_levy.to_s)
        rescue ArgumentError, TypeError
          nil
        end
        problems << [r.group_id, "needs a levy of 0 or more"] if price.nil? || price.negative?
        problems << [r.group_id, "needs an account code for its levy"] if r.current_account_code.to_s.strip.empty?
      end
      problems
    end

    def self.joinable_groups(tree, members_group_id, excluded_group_ids)
      tree.below(members_group_id).select { |g| tree.leaf?(g) && !excluded_group_ids.include?(g.id) }
    end

    # records: SubscriptionGroup, one for each group a subscription can
    # include. tree: the reader groups (Groups). excluded_group_ids: the
    # magazine's groups. admin_levy: the key of the add-on that goes to
    # the main group's admin accounts.
    def initialize(records, tree:, members_group_id:, main_group: false, admin_levy: "admin",
                   tracking_category: "Subscription group", excluded_group_ids: [])
      @excluded_group_ids = excluded_group_ids.to_a.freeze
      problems = self.class.errors(records, tree:, members_group_id:, excluded_group_ids: @excluded_group_ids)
      raise Invalid, problems if problems.any?
      @tree = tree
      @members_group_id = members_group_id
      @main_group = main_group
      @admin_levy = admin_levy.to_s
      @tracking_category = tracking_category
      order = self.class.joinable_groups(tree, members_group_id, @excluded_group_ids).map(&:id)
      @records = records.sort_by { |r| order.index(r.group_id) }.freeze
    end

    def each(&) = @records.each(&)
    def offered = @records.select(&:active)
    def group_ids = @records.map(&:group_id)

    # The form's sections, in tree order: [heading, groups offered under
    # it]. A group's heading is the group above it, or the group itself
    # when it's directly below the members group.
    def sections
      offered.map { |r| tree.find(r.group_id) }.group_by { |g| heading(g) }.to_a
    end

    def heading(group) = group.parent_id == members_group_id ? group : tree.parent(group)

    # What its invoice line says: the heading's name and the group's, such
    # as "Branches: Waikato", or just the group's when it's its own heading.
    def description(group)
      h = heading(group)
      h.id == group.id ? group.name : "#{h.name}: #{group.name}"
    end

    # The levy lines: the main group first, then the others in tree order.
    # main: the main group's id, when the organisation has main groups.
    # groups: the ids of the others chosen. life_member and
    # main_group_levy_waived make the main group's levy free;
    # group_levies_waived, without main groups, makes them all free.
    def lines(years:, main: nil, groups: [], life_member: false, main_group_levy_waived: false, group_levies_waived: false)
      raise PriceCalculator::InvalidChoice, "members don't choose a main group" if main && !main_group
      chosen = ([main].compact + groups.map { Integer(_1) }).uniq.map { |id| find_offered(id) }
      chosen = [chosen.first, *chosen.drop(1).sort_by { |r| @records.index(r) }] if main
      chosen.map do |r|
        free = main_group ? r.group_id == main && (life_member || main_group_levy_waived) : group_levies_waived
        group = tree.find(r.group_id)
        Line.new(kind: :add_on, key: "group-#{r.group_id}", description: description(group),
                 unit_amount: free ? 0 : RadiantMembershipManager.amount(r.annual_levy) * years,
                 account_codes: r.levy_account_codes, refundable: true, tracking: [[tracking_category, group.name]])
      end
    end

    # The admin levy line, sent to the main group's admin accounts.
    def admin_levy_line(line, main)
      return line unless main
      r = find_offered(Integer(main))
      line.with(account_codes: r.admin_account_codes.freeze, tracking: [[tracking_category, tree.find(r.group_id).name]].freeze)
    end

    private

    def find_offered(id)
      offered.find { |r| r.group_id == id } || raise(PriceCalculator::InvalidChoice, "#{id.inspect} is not a subscription group")
    end
  end
end
