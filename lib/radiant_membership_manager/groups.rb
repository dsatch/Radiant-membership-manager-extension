module RadiantMembershipManager
  # The reader groups, as a tree. Reader keeps the tree with the ancestry
  # gem: a group's ancestry is the ids above it joined by "/" ("1/2"), or
  # nil at the top, and groups are ordered by position.
  #
  # Settings name parent groups (the members and member roles groups);
  # every group below one, at any depth, belongs to
  # it. So an organisation can arrange and name them as it likes, such as
  # Members > Branches > each branch.
  class Groups
    include Enumerable

    Group = Data.define(:id, :name, :ancestry, :position) do
      def initialize(id:, name: nil, ancestry: nil, position: 0)
        super(id: Integer(id), name:, ancestry: ancestry.to_s.empty? ? nil : ancestry.to_s, position: position.to_i)
      end

      def ancestor_ids = ancestry.to_s.split("/").map { |id| Integer(id, 10) }
      def parent_id = ancestor_ids.last
    end

    # friends: a group's id => the id of its friends group. Friends groups
    # are below the groups they belong to, but aren't in the tree: they're
    # no part of a subscription, and don't make their group a heading.
    def initialize(groups = [], friends: {})
      @groups = groups.to_a
      @friends = friends.freeze
    end

    # The friends groups of the groups given.
    def friends_ids(group_ids) = @friends.values_at(*group_ids).compact

    def each(&) = @groups.each(&)

    # Every group below this one, at any depth, in tree order: each
    # group's children by position (then id), each followed by its own.
    # Empty for nil or a group with nothing below it.
    def below(id)
      return [] if id.nil?
      children(id).flat_map { |child| [child, *below(child.id)] }
    end

    def ids_below(id) = below(id).map(&:id)

    def find(id) = @groups.find { |g| g.id == id }
    def parent(group) = group.parent_id && find(group.parent_id)
    def leaf?(group) = children(group.id).empty?

    private

    def children(id) = @groups.select { |g| g.parent_id == id }.sort_by { |g| [g.position, g.id] }
  end
end
