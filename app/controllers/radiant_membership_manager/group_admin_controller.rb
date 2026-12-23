require "csv"
require "spreadsheet"

module RadiantMembershipManager
  # A group's members, for its secretary, at the old addresses: the three
  # lists, their email addresses and downloads, and editing a member. The
  # rules are GroupAdmin's.
  class GroupAdminController < GroupAdminBaseController
    helper_method :organisation

    def index = list("index")
    def past_members = list("past_members")
    def last_year_members = list("last_year_members")
    def friends = list("friends")
    def email = addresses("index")
    def email_past_members = addresses("past_members")
    def email_last_year_members = addresses("last_year_members")

    def email_friends = addresses("friends")

    def edit
      find_member
      find_boxes
    end

    # Saves the page's own fields, the newsletter box and the roles. The
    # old page checked nothing; now what was changed is checked, but not
    # what was already there, so an old record with a gap can be edited.
    def update
      find_member
      find_boxes
      @member.assign_attributes(posted_fields)
      changed = @member.changed & GroupAdmin::FIELDS
      @member.valid?
      @member.errors.attribute_names.each { @member.errors.delete(_1) unless changed.include?(_1.to_s) }
      return render(:edit, status: :unprocessable_entity) if @member.errors.any?

      ActiveRecord::Base.transaction do
        @member.save!(validate: false)
        save_newsletter
        save_roles
      end
      # A secretary who has handed on their role may have no access now.
      return redirect_to(after_leaving) unless AdministeredGroups.allowed?(@group, current_reader)

      flash[:notice] = mt("group_admin.updated")
      redirect_to group_admin_path(@group)
    end

    private

    def list(name)
      raise ActiveRecord::RecordNotFound unless rules.lists.include?(name)

      @list = name
      @readers = rules.sorted(rules.readers(name, members, on: Date.current))
      respond_to do |format|
        format.html { render :index }
        format.csv do
          csv = rules.csv(name, @readers, now: Time.current.to_datetime)
          send_data CSV.generate { |out| csv[:rows].each { out << _1 } }, type: "text/csv", filename: csv[:filename]
        end
        format.xls do
          xls = rules.xls(@readers, now: Time.current)
          send_data workbook(xls[:rows]), type: "application/vnd.ms-excel", filename: xls[:filename]
        end
      end
    end

    def workbook(rows)
      book = Spreadsheet::Workbook.new
      sheet = book.create_worksheet(name: "Readers export")
      rows.each_with_index { |row, i| sheet.row(i).replace(row) }
      StringIO.new.binmode.tap { book.write(_1) }.string
    end

    def addresses(name)
      raise ActiveRecord::RecordNotFound unless rules.lists.include?(name)

      @list = name
      @addresses = rules.bcc(rules.emailable(name, members, admin_ids: AdministeredGroups.admin_ids(@group), on: Date.current))
      render :email
    end

    # Only someone on one of the group's lists.
    def find_member
      @member = RadiantReader::Reader.find_by!(membership_id: params[:membership_id])
      return if rules.editable?(@member.id, members, on: Date.current)

      raise RadiantReader::ReaderError::AccessDenied, mt("group_admin.not_a_member")
    end

    def find_boxes
      @friend = rules.readers("friends", members).any? { _1.id == @member.id }
      @page_fields = AdministeredGroups.home_page_fields(@group)
      @current = rules.current?(@member.id, members)
      @roles = rules.role_boxes(@member.id, @page_fields, current: @current)
      @by_secretary = rules.secretary?(current_reader.id, @page_fields)
      @group_admin = rules.on_access_list?(@member.id, @page_fields)
      @newsletters = choices.boxes(:group_admin, @member.group_ids)
    end

    def choices = @choices ||= NewsletterChoices.new(organisation:)

    def posted_fields
      params[:reader].respond_to?(:permit) ? params[:reader].permit(*GroupAdmin::FIELDS).to_h : {}
    end

    def ticked(name) = Array(params[name]).map(&:to_s)

    # The group's home page, which names its officers, as Dean decided, or
    # the reader's account if visitors can't open it.
    def after_leaving = @group.homepage.published? ? @group.homepage.path : "/account"

    def save_newsletter
      ids, = choices.update(:group_admin, @member.group_ids, ticked(:newsletter_boxes).map(&:to_sym))
      @member.group_ids = ids if ids.sort != @member.group_ids.sort
    end

    def save_roles
      changes = rules.update_roles(@member.id, ticked(:roles), page_fields: @page_fields, current: @current, by_secretary: @by_secretary,
                                   holders: AdministeredGroups.role_holders(@group, @roles.map(&:field)))
      access = rules.update_access(@member.id, ticked(:roles).include?("group_admin"), page_fields: @page_fields,
                                   current: @current, by_secretary: @by_secretary)
      changes.page_fields.merge(access).each do |name, value|
        ::PageField.find_or_initialize_by(page_id: @group.homepage_id, name:).update!(content: value)
      end
      changes.leave.each { |id, groups| RadiantReader::Membership.where(reader_id: id, group_id: groups).destroy_all }
      changes.join.each do |id, groups|
        groups.each { RadiantReader::Membership.find_or_create_by!(reader_id: id, group_id: _1) }
      end
    end
  end
end
