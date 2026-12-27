module RadiantMembershipManager
  # Choosing each group's first secretary, on the Setup page. The groups
  # that share a home page share its secretary. One that's chosen is left
  # as it is, since the secretary hands the role on.
  class SetupOfficers
    Row = Data.define(:page, :groups, :secretary, :email) do
      def name = groups.map(&:name).to_sentence
      # Whether anyone's in the groups yet, to be chosen.
      def anyone? = RadiantReader::Membership.exists?(group_id: groups.map(&:id))
    end

    attr_reader :errors

    def initialize(posted = nil)
      @posted = posted
      @errors = []
    end

    # Whether the organisation's groups have secretaries.
    def used? = organisation[:secretary_group_id].present? || organisation.group_roles.key?("secretary")

    def rows
      @rows ||= groups.select(&:homepage).group_by(&:homepage).map do |page, sharing|
        Row.new(page:, groups: sharing, secretary: secretary_of(sharing.first), email: @posted&.dig(page.id.to_s).to_s.strip)
      end
    end

    # The groups with no page to name a secretary on.
    def homeless = groups.reject(&:homepage)

    def save
      rows.each { appoint(_1) if _1.email.present? && _1.secretary.nil? }
      errors.empty?
    end

    private

    def st(key, **) = I18n.t("radiant_membership_manager.admin.setup.officers.#{key}", **)
    def organisation = @organisation ||= RadiantMembershipManager.organisation

    def groups
      @groups ||= begin
        excluded = MagazineTierRecord.where.not(group_id: nil).pluck(:group_id)
        ids = organisation.members_group_id ? SubscriptionGroups.joinable_groups(Pricing.new(organisation).tree, organisation.members_group_id, excluded).map(&:id) : []
        found = RadiantReader::Group.where(id: ids).index_by(&:id)
        ids.filter_map { found[_1] }
      end
    end

    def secretary_of(group)
      id = AdministeredGroups.home_page_fields(group)["secretary_reader_id"]
      RadiantReader::Reader.find_by(id:) if id.present?
    end

    # As the group admin pages would, had the group a secretary to do it.
    def appoint(row)
      reader = RadiantReader::Reader.find_by("LOWER(email) = ?", row.email.downcase)
      return errors << st("errors.no_reader", group: row.name, email: row.email) unless reader
      return errors << st("errors.not_member", group: row.name, name: reader.name) unless reader.group_ids.intersect?(row.groups.map(&:id))

      ::PageField.find_or_initialize_by(page_id: row.page.id, name: "secretary_reader_id").update!(content: reader.id.to_s)
      [organisation[:secretary_group_id], organisation.group_roles["secretary"]].compact.map(&:to_i).uniq.each do |group_id|
        RadiantReader::Membership.find_or_create_by!(reader_id: reader.id, group_id:)
      end
    end
  end
end
