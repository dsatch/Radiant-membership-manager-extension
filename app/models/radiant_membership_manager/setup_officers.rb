module RadiantMembershipManager
  # The setup wizard's officers: the home page and secretary of each group
  # members can choose. One that's set is left as it is: the page is changed
  # on the group's page, and the role handed on by the secretary.
  class SetupOfficers
    Row = Data.define(:group, :homepage, :secretary, :path, :email)

    attr_reader :errors

    def initialize(posted = nil)
      @posted = posted
      @errors = []
    end

    def rows
      @rows ||= groups.map do |group|
        posted = @posted&.dig(group.id.to_s)
        Row.new(group:, homepage: group.homepage, secretary: secretary_of(group), path: posted&.dig(:path).to_s.strip, email: posted&.dig(:email).to_s.strip)
      end
    end

    def save
      rows.each do |row|
        page = row.homepage || (find_page(row) if row.path.present?)
        row.group.update!(homepage: page) if page && row.homepage.nil?
        appoint(row, page) if row.email.present? && row.secretary.nil?
      end
      errors.empty?
    end

    private

    def st(key, **) = I18n.t("radiant_membership_manager.admin.setup.officers.#{key}", **)

    def groups
      organisation = RadiantMembershipManager.organisation
      tree = Pricing.new(organisation).tree
      excluded = MagazineTierRecord.where.not(group_id: nil).pluck(:group_id)
      ids = SubscriptionGroups.joinable_groups(tree, organisation.members_group_id, excluded).map(&:id)
      found = RadiantReader::Group.where(id: ids).index_by(&:id)
      ids.filter_map { found[_1] }
    end

    def secretary_of(group)
      id = AdministeredGroups.home_page_fields(group)["secretary_reader_id"] if group.homepage_id
      RadiantReader::Reader.find_by(id:) if id.present?
    end

    # By its address, with or without the site's own at the front.
    def find_page(row)
      path = row.path.sub(%r{\Ahttps?://[^/]+}i, "")
      page = ::Page.find_by_path(path, false)
      return page if page && !page.is_a?(::FileNotFoundPage)

      errors << st("errors.no_page", group: row.group.name, path: row.path)
      nil
    rescue ::Page::MissingRootPageError
      errors << st("errors.no_page", group: row.group.name, path: row.path)
      nil
    end

    # As the group admin pages would, had the group a secretary to do it.
    def appoint(row, page)
      return errors << st("errors.needs_page", group: row.group.name) unless page || errors.any?
      return unless page

      reader = RadiantReader::Reader.find_by("LOWER(email) = ?", row.email.downcase)
      return errors << st("errors.no_reader", group: row.group.name, email: row.email) unless reader
      return errors << st("errors.not_member", group: row.group.name, name: reader.name) unless reader.group_ids.include?(row.group.id)

      ::PageField.find_or_initialize_by(page_id: page.id, name: "secretary_reader_id").update!(content: reader.id.to_s)
      organisation = RadiantMembershipManager.organisation
      [organisation[:secretary_group_id], organisation.group_roles["secretary"]].compact.map(&:to_i).uniq.each do |group_id|
        RadiantReader::Membership.find_or_create_by!(reader_id: reader.id, group_id:)
      end
    end
  end
end
