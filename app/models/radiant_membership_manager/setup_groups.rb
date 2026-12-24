module RadiantMembershipManager
  # The setup wizard's groups: the reader groups the settings name, chosen
  # from those there are or made here, and the groups members can choose,
  # such as branches. A group that's already set is left as it is.
  class SetupGroups
    NEW = "new".freeze
    REQUIRED = %w[members secretary].freeze
    KINDS = %w[members secretary newsletter non_members past_members non_renewed_members resigned roles].freeze
    # Reapplying the subscription groups looks after these, so they can't be
    # among those a subscription includes.
    OUTSIDE = %w[newsletter non_members past_members non_renewed_members resigned].freeze

    # A group to choose: its setting, the group that has it (or nil), and
    # what the form shows: the choice ("new", an id or blank) and new name.
    Row = Data.define(:kind, :group, :choice, :name) do
      def required? = REQUIRED.include?(kind)
    end

    attr_reader :errors, :heading, :names

    def self.key(kind) = "membership.#{kind}_group_id"

    # What the settings say now that can't work.
    def self.problems(organisation)
      groups = KINDS.to_h { |kind| [kind, RadiantReader::Group.find_by(id: organisation[:"#{kind}_group_id"])] }
      missing = KINDS.select { |kind| groups[kind].nil? && (kind == "members" || organisation[:"#{kind}_group_id"]) }
      found = missing.map { |kind| st("problems.no_group", kind: st("groups.kinds.#{kind}.name")) }
      return found unless (members = groups["members"])

      inside = OUTSIDE.select { |kind| groups[kind] && [groups[kind].id, *groups[kind].ancestor_ids].include?(members.id) }
      found + inside.map { |kind| st("problems.inside_members", kind: st("groups.kinds.#{kind}.name"), members: members.name) }
    end

    def self.st(key, **) = I18n.t("radiant_membership_manager.admin.setup.#{key}", **)

    def initialize(posted = nil)
      @posted = posted
      @errors = []
      @heading = posted ? posted[:heading].to_s.strip : (choosable_heading&.name || st("groups.heading_default"))
      @names = posted ? posted[:names].to_s.lines.map(&:strip).reject(&:empty?).uniq(&:downcase) : []
    end

    def rows
      @rows ||= KINDS.map do |kind|
        group = set_group(kind)
        posted = @posted&.dig(:groups, kind)
        name = posted ? posted[:name].to_s.strip : st("groups.kinds.#{kind}.default")
        Row.new(kind:, group:, name:, choice: group ? group.id.to_s : (posted ? posted[:choice].to_s : suggested(kind, name)))
      end
    end

    def members = set_group("members")

    # The groups to choose from, in tree order, as [name, id].
    def options
      tree = Groups.new(RadiantReader::Group.where(friends: false).map { Groups::Group.new(id: _1.id, name: _1.name, ancestry: _1.ancestry, position: _1.position.to_i) })
      top = tree.reject(&:parent_id)
      top.flat_map { |group| [group, *tree.below(group.id)] }.map { |g| ["#{'– ' * g.ancestor_ids.size}#{g.name}", g.id.to_s] }
    end

    # Makes and sets what was chosen, all or nothing: the caller's
    # transaction is rolled back if there are errors.
    def save
      check
      return false if errors.any?

      chosen = rows.reject(&:group).reject { _1.choice.empty? }
      chosen.each do |row|
        group = row.choice == NEW ? make(row.name) : RadiantReader::Group.find(row.choice)
        ::Radiant::Config[self.class.key(row.kind)] = group.id.to_s if group
      end
      make_choosable if errors.empty? && names.any?
      errors.concat(self.class.problems(RadiantMembershipManager.organisation)) if errors.empty?
      errors.empty?
    end

    private

    def st(...) = self.class.st(...)
    def set_group(kind) = RadiantReader::Group.find_by(id: ::Radiant::Config[self.class.key(kind)].presence)
    def named(name) = RadiantReader::Group.all.find { _1.name.to_s.casecmp?(name) }

    def suggested(kind, name) = named(name)&.id&.to_s || (kind == "roles" ? "" : NEW)

    # Where the groups members choose already are, if they're all under one.
    def choosable_heading
      headings = members&.children&.where(friends: false)&.select { |g| g.children.where(friends: false).any? } || []
      headings.first if headings.one?
    end

    def check
      open = rows.reject(&:group)
      open.each do |row|
        label = st("groups.kinds.#{row.kind}.name")
        errors << st("groups.errors.required", kind: label) if row.required? && row.choice.empty?
        errors << st("groups.errors.no_name", kind: label) if row.choice == NEW && row.name.empty?
        errors << st("groups.errors.gone", kind: label) unless ["", NEW].include?(row.choice) || RadiantReader::Group.exists?(id: row.choice)
      end
      taken = rows.map(&:choice).reject { ["", NEW].include?(_1) }.tally.select { _2 > 1 }.keys
      taken.each { |id| errors << st("groups.errors.twice", name: RadiantReader::Group.find_by(id:)&.name) }
    end

    def make(name, parent: nil)
      group = RadiantReader::Group.new(name:)
      group.parent = parent if parent
      return group if group.save

      errors << "#{name}: #{group.errors.full_messages.to_sentence}"
      nil
    end

    # The groups named, below the heading, below the members group. Those
    # there already are left.
    def make_choosable
      top = members or return
      parent = heading.empty? ? top : (child(top, heading) || make(heading, parent: top)) or return
      # A group with its own levy can't become a heading.
      return errors << st("groups.errors.has_levy", name: parent.name) if SubscriptionGroupRecord.exists?(group_id: parent.id)

      names.each { |name| child(parent, name) || make(name, parent:) }
    end

    def child(parent, name) = parent.children.find { _1.name.to_s.casecmp?(name) }
  end
end
