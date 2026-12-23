module RadiantMembershipManager
  # Which groups' branch admin pages a reader may open, from the fields on
  # each group's home page (BranchAdmin.allowed?), and those groups'
  # members and roles, as BranchAdmin takes them.
  module BranchGroups
    ACCESS_FIELDS = %w[secretary_reader_id branch_admin_access_reader_ids].freeze

    module_function

    # Fix: a group with no home page can't be opened. The old check failed.
    def allowed?(group, reader)
      return false unless reader && group.homepage && !group.friends?

      allowed_by?(home_page_fields(group), reader)
    end

    # Whether a group has branch admin pages to link to: one members can
    # choose (below the members group, none below it) with a home page.
    def branch?(group)
      members = ::Radiant::Config["membership.members_group_id"].to_s.strip
      group.homepage_id.present? && !members.empty? && group.ancestor_ids.map(&:to_s).include?(members) && !group.friends? && group.children.where(friends: false).none?
    end

    # The groups a reader administers, in the groups' order.
    def administered_by(reader)
      fields = ::PageField.where(name: ACCESS_FIELDS).where.not(content: [nil, ""]).group_by(&:page_id)
      pages = fields.select { |_, list| allowed_by?(list.to_h { [_1.name, _1.content] }, reader) }.keys
      RadiantReader::Group.where(homepage_id: pages, friends: false).to_a
    end

    # The group's home page's fields, name => content.
    def home_page_fields(group) = ::PageField.where(page_id: group.homepage_id).to_h { [_1.name, _1.content] }

    # Everyone who could be on one of the group's lists: its readers, its
    # friends, and those with a subscription that included it.
    def members(group, friends: nil, on: Date.current)
      past = Subscription.where(id: GroupSubscription.where(group_id: group.id).select(:subscription_id)).select(:reader_id)
      readers = RadiantReader::Reader.in_any_group([group, *friends]).or(RadiantReader::Reader.where(id: past))
      ReportData.members(on:, readers:)
    end

    # Role field => the ids of the readers holding it for other groups.
    def role_holders(group, fields)
      others = RadiantReader::Group.unscoped.where.not(homepage_id: [nil, group.homepage_id]).select(:homepage_id)
      ::PageField.where(name: fields.map { "#{_1}_reader_id" }, page_id: others).each_with_object({}) do |field, held|
        (held[field.name.delete_suffix("_reader_id")] ||= []) << field.content.to_i
      end
    end

    # The ids of the group's branch admins.
    def admin_ids(group) = BranchAdmin.admin_ids(**access(home_page_fields(group)))

    def allowed_by?(fields, reader) = BranchAdmin.allowed?(reader.id, **access(fields))

    def access(fields)
      { secretary_reader_id: fields["secretary_reader_id"], access_reader_ids: fields["branch_admin_access_reader_ids"] }
    end
  end
end
