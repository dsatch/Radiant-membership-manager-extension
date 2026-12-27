module RadiantMembershipManager
  # The reader groups with a job: those the settings name. The guided setup
  # makes or uses them (SetupGuideGroups and SetupGuideDetails).
  class SetupGroups
    NEW = "new".freeze
    KINDS = %w[members secretary newsletter non_members past_members non_renewed_members resigned roles].freeze
    # Reapplying the subscription groups looks after these, so they can't be
    # among those a subscription includes.
    OUTSIDE = %w[newsletter non_members past_members non_renewed_members resigned].freeze

    # A job, the group that has it (or nil), and otherwise the choice made
    # for it: one with its usual name that's there (its id), or a new one.
    Row = Data.define(:kind, :group, :choice, :name)

    def self.key(kind) = "membership.#{kind}_group_id"
    def self.st(key, **) = I18n.t("radiant_membership_manager.admin.setup.#{key}", **)

    # What the settings say now that can't work, as [kind, sentence].
    def self.problems(organisation)
      groups = KINDS.to_h { |kind| [kind, RadiantReader::Group.find_by(id: organisation[:"#{kind}_group_id"])] }
      missing = KINDS.select { |kind| groups[kind].nil? && (kind == "members" || organisation[:"#{kind}_group_id"]) }
      found = missing.map { |kind| [kind, st("problems.no_group", kind: st("groups.kinds.#{kind}.name"))] }
      return found unless (members = groups["members"])

      inside = OUTSIDE.select { |kind| groups[kind] && [groups[kind].id, *groups[kind].ancestor_ids].include?(members.id) }
      found + inside.map { |kind| [kind, st("problems.inside_members", kind: st("groups.kinds.#{kind}.name"), members: members.name)] }
    end

    def self.rows
      KINDS.map do |kind|
        group = RadiantReader::Group.find_by(id: ::Radiant::Config[key(kind)].presence)
        name = st("groups.kinds.#{kind}.default")
        there = group || RadiantReader::Group.all.find { _1.name.to_s.casecmp?(name) }
        Row.new(kind:, group:, name:, choice: there ? there.id.to_s : NEW)
      end
    end
  end
end
