module RadiantMembershipManager
  module MemberPages
    # The old views' Group lookups, over the test's groups: the branches
    # and special interest groups (the groups under those headings) and
    # the marketplace group, each with its levy.
    module OldViewGroups
      OldGroup = Struct.new(:id, :name, :annual_levy)

      module_function

      def under(heading)
        parent = RadiantReader::Group.find_by(name: heading)
        return [] unless parent

        RadiantReader::Group.all.select { _1.parent_id == parent.id }.sort_by(&:name).map { old(_1) }
      end

      def old(group) = OldGroup.new(group.id, group.name, SubscriptionGroupRecord.find_by(group_id: group.id)&.annual_levy)
      def branches = under("Branches")
      def action_groups = Struct.new(:groups) { def all(*) = groups }.new(under("Special Interest Groups"))
      def fft_group = old(RadiantReader::Group.find_by!(name: "Farm Forestry Timbers"))
    end

    # A new subscription as the old views read it: the old attributes
    # from the generic ones. The form builder reads this, not the record.
    class OldSubscription < SimpleDelegator
      # running: the old add-features page showed the running subscription
      # itself, so the form and its credit lines took it as active.
      def initialize(subscription, running: false)
        super(subscription)
        @running = running
      end

      def to_model = self
      def active?(*) = @running || __getobj__.active?
      def new_record? = !@running && __getobj__.new_record?

      def chosen = __getobj__.chosen_group_ids
      def belongs_to_fft = chosen.include?(OldViewGroups.fft_group.id)
      def branches = OldViewGroups.branches.select { chosen.include?(_1.id) }
      def action_groups = OldViewGroups.action_groups.all.select { chosen.include?(_1.id) }
      def branch_ids = branches.map(&:id)
      def action_group_ids = action_groups.map(&:id)
      def main_branch_id = main_group_id
      def main_branch_name = RadiantReader::Group.find_by(id: main_group_id)&.name
      def receive_tree_grower_magazine? = magazine_tier.present?
      def nz_tree_grower_copies = magazine_copies
      def level_name = LevelRecord.find_by(key: level)&.name
    end
  end
end
