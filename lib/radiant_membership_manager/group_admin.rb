require "date"
require "active_support/core_ext/object/blank"
require "active_support/core_ext/string/inflections"

module RadiantMembershipManager
  # The group admin pages, where a group's secretary sees its members:
  # who may open them, the three lists, the email list and the downloads,
  # for the engine to show. Ported unchanged from GroupAdminController
  # (NZFFA's at bf0b6f3, the same on Specialty Timbers' production
  # branch), apart from the fixes and decisions noted.
  class GroupAdmin
    # The lists, by the old actions' names: the group's readers, everyone
    # whose subscription included the group and expired by the end of last
    # year, and those whose expired last year, less anyone in the group.
    LISTS = %w[index past_members last_year_members].freeze

    # The group's friends (GroupFriends), listed when it has a friends group.
    FRIENDS = "friends".freeze

    # The downloads' columns, as before.
    COLUMNS = %w[name email phone postal_address].freeze

    # The reader's details a secretary can change on the edit page: the
    # old form's fields, by name, as decided. Not the email address, which
    # the old form had: members change their own, as Dean decided.
    FIELDS = %w[forename surname nickname post_line1 post_line2 post_city post_province post_country postcode
                phone mobile notes].freeze

    # A role box on the edit page: the home page field (without
    # _reader_id), the role's reader group (nil if it has none), and
    # whether the reader holds the role in this group.
    Role = Data.define(:field, :group_id, :ticked)

    # What saving the role boxes changes: the group's home page fields
    # (field_reader_id => reader id as text, or nil to clear), and the
    # reader groups to join and leave, reader id => [group ids].
    RoleChanges = Data.define(:page_fields, :join, :leave)

    attr_reader :organisation, :group

    # group: the reader group (Groups::Group). friends_group_id: its
    # friends group, if it has one.
    def initialize(organisation:, group:, friends_group_id: nil)
      @organisation = organisation
      @friends_group_id = friends_group_id
      @group = group
    end

    def lists = @friends_group_id ? [*LISTS, FRIENDS] : LISTS

    # Whether a reader may open a group's pages: the reader ids in its
    # home page's group_admin_access_reader_ids field, separated by
    # commas, and the one in its secretary_reader_id field, as before.
    def self.allowed?(reader_id, secretary_reader_id:, access_reader_ids:)
      admin_ids(secretary_reader_id:, access_reader_ids:).include?(reader_id)
    end

    # The ids of a group's admins, from the same fields.
    def self.admin_ids(secretary_reader_id:, access_reader_ids:)
      [*access_reader_ids.to_s.split(","), secretary_reader_id].map(&:to_i).reject(&:zero?).uniq
    end

    # A list's readers a group admin may email, by message or from the
    # email page, as Dean decided: with a newsletter group, only those in
    # it, and the group's admins.
    def emailable(list, members, admin_ids:, on: Date.today)
      newsletter = organisation.newsletter_group_id
      readers(list, members, on:).select { |r| newsletter.nil? || r.group_ids.include?(newsletter) || admin_ids.include?(r.id) }
    end

    # The readers (Reports::Subscriber) on a list, from every reader
    # (Members::Member, with their subscriptions and each subscription's
    # groups). Past members are found from any subscription, as before:
    # paid, unpaid or cancelled. Last year's leave out one that expired on
    # 1 January, as the old query did.
    def readers(list, members, on: Date.today)
      last_year = on.year - 1
      first, last = Date.new(last_year, 1, 1), Date.new(last_year, 12, 31)
      case list
      when "index" then members.map(&:reader).select { |r| in_group?(r) }
      when "past_members" then past(members) { |expires| expires <= last }
      when "last_year_members" then past(members) { |expires| expires > first && expires <= last }
      when FRIENDS then members.map(&:reader).select { |r| friend?(r) && !in_group?(r) }
      else raise ArgumentError, "unknown list: #{list}"
      end
    end

    # The page's order: by surname, as before. (The old page failed when
    # a reader had no surname; they come first.)
    def sorted(readers) = readers.sort_by { |r| r.surname.to_s }

    # The email page's text, for the BCC field: "Name" <address>, joined
    # by commas, leaving out readers with no address or a placeholder one.
    def bcc(readers)
      readers.reject { |r| r.email.nil? || organisation.placeholder_email?(r.email) }
             .map { |r| %("#{name(r)}" <#{r.email}>) }.join(", ")
    end

    # The CSV download, as rows and a file name. The old name had no
    # .csv; it now ends in one, as the conference's group download does.
    def csv(list, readers, now: DateTime.now)
      { rows: [[organisation.member_number_column, *COLUMNS], *readers.map { |r| row(r) }], filename: "#{slugify(group.name)}_#{list}_#{now}.csv" }
    end

    # The Excel download, as rows (a title, the headings, then a row each)
    # and a file name, for the engine to write.
    def xls(readers, now: Time.now)
      headings = [organisation.member_number_column.capitalize, *%w[Name Email Phone Postal_address_string]]
      { rows: [["#{group.name} downloaded #{now.strftime('%Y-%m-%d')}"], headings, *readers.map { |r| row(r) }],
        filename: "#{slugify(group.name)}-#{now.strftime('%Y-%m-%d')}.xls" }
    end

    # Whether a secretary may edit a reader: only readers on one of the
    # group's lists, as decided.
    def editable?(reader_id, members, on: Date.today)
      lists.any? { |list| readers(list, members, on:).any? { |r| r.id == reader_id } }
    end

    # Whether a reader is the group's secretary, who alone, as Dean
    # decided, hands on that role and says who its other group admins are.
    def secretary?(reader_id, page_fields) = page_fields["secretary_reader_id"].to_i == reader_id

    # Whether a reader is on the group's list of group admins. (Its
    # secretary is one without being on it.)
    def on_access_list?(reader_id, page_fields) = access_list(page_fields).include?(reader_id)

    # Saving the group admin box: the home page field that changes, if
    # any, by name. by_secretary: whether the group's secretary is saving
    # it. Only readers in the group now can be added (current).
    def update_access(reader_id, ticked, page_fields:, current:, by_secretary:)
      list = access_list(page_fields)
      return {} if !by_secretary || ticked == list.include?(reader_id) || (ticked && !current)

      { "group_admin_access_reader_ids" => (ticked ? [*list, reader_id] : list - [reader_id]).join(", ") }
    end

    def access_list(page_fields)
      self.class.admin_ids(secretary_reader_id: nil, access_reader_ids: page_fields["group_admin_access_reader_ids"])
    end
    private :access_list

    # Whether a reader is in the group now, not only on its past lists.
    def current?(reader_id, members) = readers("index", members).any? { _1.id == reader_id }

    # The role boxes on the edit page, from the group roles setting and
    # the group's home page fields (field_reader_id => reader id as text).
    # As decided, these replace the old form's councillor, president and
    # newsletter editor boxes, which put the reader in role groups
    # shared by every group, with no record of which group's role it was.
    #
    # current: whether the reader is in the group now (current?). Only
    # they can be given a role, as Dean decided; anyone else has boxes
    # only for the roles they still hold, to take them out.
    def role_boxes(reader_id, page_fields, current:)
      boxes = organisation.group_roles.map do |field, group_id|
        Role.new(field:, group_id:, ticked: page_fields["#{field}_reader_id"].to_s.strip == reader_id.to_s)
      end
      current ? boxes : boxes.select(&:ticked)
    end

    # Saving the role boxes for a reader. ticked: the fields of the ticked
    # boxes. page_fields: the group's home page fields. holders: field =>
    # the reader ids holding that role on other groups' home pages.
    #
    # Ticking a role makes the reader this group's holder, in place of
    # whoever held it, and puts them in the role's group. Whoever held it
    # before, or a reader whose box is unticked, leaves the role's group
    # unless they hold the role in another group. The secretary role can't
    # be unticked, so a group always has a secretary: a secretary hands it
    # on by ticking it for their successor. No other group admin can
    # (by_secretary: whether the group's secretary is saving).
    def update_roles(reader_id, ticked, page_fields:, current:, by_secretary:, holders: {})
      fields, join, leave = {}, Hash.new { |h, k| h[k] = [] }, Hash.new { |h, k| h[k] = [] }
      role_boxes(reader_id, page_fields, current:).each do |role|
        next if role.field == "secretary" && !by_secretary

        key = "#{role.field}_reader_id"
        if ticked.include?(role.field) && !role.ticked
          previous = page_fields[key].to_s.strip
          fields[key] = reader_id.to_s
          join[reader_id] << role.group_id if role.group_id
          unless role.group_id.nil? || previous.empty? || held_elsewhere?(role.field, previous.to_i, holders)
            leave[previous.to_i] << role.group_id
          end
        elsif !ticked.include?(role.field) && role.ticked && role.field != "secretary"
          fields[key] = nil
          leave[reader_id] << role.group_id unless role.group_id.nil? || held_elsewhere?(role.field, reader_id, holders)
        end
      end
      RoleChanges.new(page_fields: fields, join: join.to_h, leave: leave.to_h)
    end

    # The reader's name, as ReaderMixin#name: forename and surname with
    # runs of spaces squeezed, or else what the site calls them.
    def name(reader)
      reader.forename.present? && reader.surname.present? ? "#{reader.forename} #{reader.surname}".squeeze(" ") : reader.name
    end

    # The postal address, as ReaderMixin#postal_address_array: the lines
    # that aren't blank, with the town and postcode on one.
    def address_lines(r) = [r.post_line1, r.post_line2, "#{r.post_city} #{r.postcode}", r.post_province, r.post_country].select(&:present?)

    private

    def in_group?(reader) = reader.group_ids.include?(group.id)
    def friend?(reader) = !@friends_group_id.nil? && reader.group_ids.include?(@friends_group_id)

    # Not friends, who may have an old subscription they never paid for.
    def past(members)
      members.select do |m|
        m.subscriptions.any? { |s| s.group_ids.include?(group.id) && yield(s.expires_on) } &&
          !in_group?(m.reader) && !friend?(m.reader)
      end.map(&:reader)
    end

    def held_elsewhere?(field, reader_id, holders) = holders.fetch(field, []).include?(reader_id)

    def row(r) = [r.membership_id, name(r), r.email, r.phone, address_lines(r).join("\n")]

    # Radiant's String#slugify was the stringex gem's parameterize; Active
    # Support's gives the same for ordinary names ("Heritage Trees" is
    # heritage-trees), though stringex spelled out some symbols, such as
    # & as "and".
    def slugify(text) = text.to_s.parameterize
  end
end
