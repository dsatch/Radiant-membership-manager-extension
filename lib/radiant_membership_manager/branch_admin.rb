require "date"
require "active_support/core_ext/object/blank"
require "active_support/core_ext/string/inflections"

module RadiantMembershipManager
  # The branch admin pages, where a group's secretary sees its members:
  # who may open them, the three lists, the email list and the downloads,
  # for the engine to show. Ported unchanged from BranchAdminController
  # (NZFFA's at bf0b6f3, the same on Specialty Timbers' production
  # branch), apart from the fixes noted. The edit page comes later.
  class BranchAdmin
    # The lists, by the old actions' names: the group's readers, everyone
    # whose subscription included the group and expired by the end of last
    # year, and those whose expired last year, less anyone in the group.
    LISTS = %w[index past_members last_year_members].freeze

    # The downloads' columns, as before.
    COLUMNS = %w[nzffa_membership_id name email phone postal_address].freeze

    attr_reader :organisation, :group

    # group: the reader group (Groups::Group).
    def initialize(organisation:, group:)
      @organisation = organisation
      @group = group
    end

    # Whether a reader may open a group's pages: the reader ids in its
    # home page's branch_admin_access_reader_ids field, separated by
    # commas, and the one in its secretary_reader_id field, as before.
    def self.allowed?(reader_id, secretary_reader_id:, access_reader_ids:)
      allowed = access_reader_ids.to_s.split(",").map(&:to_i)
      allowed << secretary_reader_id.to_i
      allowed.include?(reader_id)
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
      { rows: [COLUMNS, *readers.map { |r| row(r) }], filename: "#{slugify(group.name)}_#{list}_#{now}.csv" }
    end

    # The Excel download, as rows (a title, the headings, then a row each)
    # and a file name, for the engine to write.
    def xls(readers, now: Time.now)
      headings = %w[Nzffa_membership_id Name Email Phone Postal_address_string]
      { rows: [["#{group.name} downloaded #{now.strftime('%Y-%m-%d')}"], headings, *readers.map { |r| row(r) }],
        filename: "#{slugify(group.name)}-#{now.strftime('%Y-%m-%d')}.xls" }
    end

    # The reader's name, as ReaderMixin#name: forename and surname with
    # runs of spaces squeezed, or nil unless both are there.
    def name(reader) = ("#{reader.forename} #{reader.surname}".squeeze(" ") if reader.forename.present? && reader.surname.present?)

    # The postal address, as ReaderMixin#postal_address_array: the lines
    # that aren't blank, with the town and postcode on one.
    def address_lines(r) = [r.post_line1, r.post_line2, "#{r.post_city} #{r.postcode}", r.post_province, r.post_country].select(&:present?)

    private

    def in_group?(reader) = reader.group_ids.include?(group.id)

    def past(members)
      members.select do |m|
        m.subscriptions.any? { |s| s.group_ids.include?(group.id) && yield(s.expires_on) } && !in_group?(m.reader)
      end.map(&:reader)
    end

    def row(r) = [r.membership_id, name(r), r.email, r.phone, address_lines(r).join("\n")]

    # Radiant's String#slugify was the stringex gem's parameterize; Active
    # Support's gives the same for ordinary names ("Heritage Trees" is
    # heritage-trees), though stringex spelled out some symbols, such as
    # & as "and".
    def slugify(text) = text.to_s.parameterize
  end
end
