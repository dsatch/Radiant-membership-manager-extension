require "test_helper"
require "json"
require "open3"
require "rbconfig"

class GroupAdminTest < Minitest::Test
  include MembershipFixtures

  LEGACY = File.expand_path("../legacy", __dir__)
  Subscriber = Reports::Subscriber
  Member = Members::Member
  ORG = { "membership.own_member_numbers?" => "true", "membership.member_id_label" => "Membership ID",
          "membership.name" => "NZFFA", "membership.website" => "https://www.nzffa.org.nz",
          "membership.sender_email" => "noreply@nzffa.org.nz", "membership.secretary_group_id" => "219",
          "membership.placeholder_email_domain" => "nzffa.org.nz" }.freeze
  GROUP = Groups::Group.new(id: 12, name: "Heritage Trees")

  L = Date.today.year - 1
  def self.day(year, md) = "#{year}-#{md}"

  # Readers: id, member number, forename, surname, email, phone, address
  # parts [line1, line2, city, province, country, postcode], groups, and
  # subscriptions as [id, expires, paid?, cancelled?, groups].
  READERS = [
    [41, "N41", "Ann", "Smith", "ann@example.com", "07 123", ["1 Main St", nil, "Hamilton", "Waikato", nil, "3200"], [12, 5],
     [[1, day(L + 1, "12-31"), true, false, [12]]]],
    [42, "N42", "Bob  ", "Jones", "1234@nzffa.org.nz", nil, [nil, nil, nil, nil, nil, nil], [12], []],
    [43, "N43", "Cy", "Adams", "cy@example.com", "021", ["RD 2", "", "Cambridge", nil, "New Zealand", nil], [5],
     [[2, day(L, "06-30"), true, false, [12, 13]]]],
    [44, "N44", "Di", "Brown", "di@example.com", nil, ["PO Box 1", nil, nil, nil, nil, "3240"], [],
     [[3, day(L, "01-01"), true, false, [12]]]],
    [45, "N45", "Ed", "Clark", "ed@example.com", nil, [nil, nil, nil, nil, nil, nil], [],
     [[4, day(L - 3, "12-31"), false, true, [12]]]],
    [46, "N46", "Fay", "Diaz", "fay@example.com", nil, [nil, nil, nil, nil, nil, nil], [12],
     [[5, day(L, "12-31"), true, false, [12]]]],
    [47, "N47", "Gus", "Evans", nil, nil, [nil, nil, nil, nil, nil, nil], [],
     [[6, day(L, "12-31"), true, false, [12]]]],
    [48, "N48", "Hal", "Ford", "hal@example.com", nil, [nil, nil, nil, nil, nil, nil], [],
     [[7, day(L, "05-05"), true, false, [13]]]],
    [49, "N49", nil, "Green", "noname@example.com", nil, [nil, nil, nil, nil, nil, nil], [12], []]
  ].freeze

  # Runs NZFFA's BranchAdminController and its index and email views'
  # expressions (copies in test/legacy/stnz) in a separate Ruby, with
  # GroupSubscription.find and Reader.find answering their SQL conditions
  # in Ruby as MySQL would (a date compared with a time is at midnight,
  # and REGEXP ignores case).
  def old_page(action, format: "html")
    script = <<~'RUBY'
      require "json"
      require "date"
      require "csv"
      require "active_support"
      require "active_support/core_ext"
      legacy, action, format, readers = ARGV[0], ARGV[1], ARGV[2], JSON.parse(ARGV[3])
      class NzffaSettings
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
      end
      class MarketplaceController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
      end
      FasterCSV = CSV
      # Radiant's slugify was stringex's parameterize, not installed here;
      # for "Heritage Trees" both give heritage-trees.
      class String; def slugify = parameterize; end
      Sub = Struct.new(:id, :reader_id, :expires_on, :group_ids)
      GS = Struct.new(:subscription_id)
      class GroupSubscription
        def self.find(_, conditions:, **)
          sql, group_id, *times = conditions
          Sub::ALL.select { |s| s.group_ids.include?(group_id) }.select do |s|
            t = s.expires_on.to_time
            sql.include?("expires_on > ?") ? t > times[0] && t < times[1] : t < times[0]
          end.map { GS.new(_1.id) }
        end
      end
      Sub::ALL = []
      class Subscription; def self.find(ids) = Sub::ALL.select { ids.include?(_1.id) }; end
      G = Struct.new(:id, :name) do
        def readers = Reader::ALL.select { _1.group_ids.include?(id) }
        def reader_ids = readers.map(&:id)
      end
      class Group; def self.find(_) = G.new(12, "Heritage Trees"); end
      class Reader
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        attr_accessor :id, :nzffa_membership_id, :forename, :surname, :email, :phone, :mobile, :group_ids,
                      :post_line1, :post_line2, :post_city, :post_province, :post_country, :postcode
        def self.find(_, conditions:)
          if conditions.is_a?(Hash)
            ALL.select { conditions[:id].include?(_1.id) }
          else
            ALL.select { |r| conditions[1].include?(r.id) && !r.email.nil? && r.email !~ /[0-9]+@nzffa.org.nz/i }
          end
        end
      end
      load File.join(legacy, "nzffa/reader_mixin.rb")
      Reader.include(ReaderMixin)
      Reader::ALL = readers.map do |id, number, fore, sur, email, phone, address, groups, subs|
        subs.each { |sid, e, _, _, g| Sub::ALL << Sub.new(sid, id, Date.parse(e), g) }
        Reader.new.tap do |r|
          r.id, r.nzffa_membership_id, r.forename, r.surname, r.email, r.phone, r.group_ids = id, number, fore, sur, email, phone, groups
          r.post_line1, r.post_line2, r.post_city, r.post_province, r.post_country, r.postcode = address
        end
      end
      Fmt = Struct.new(:want) do
        %w[html csv xls].each { |f| define_method(f) { |&b| @ran = b if f == want } }
        def ran = @ran
      end
      module Spreadsheet
        class Workbook
          ROWS = []
          def create_worksheet(*) = self
          def row(i) = (ROWS[i] ||= []).tap { |r| r.define_singleton_method(:replace) { |v| ROWS[i] = v } }
          def write(*) = nil
        end
      end
      class Tempfile; def self.new(*) = Struct.new(:path).new("x"); end
      load File.join(legacy, "stnz/branch_admin_controller.rb")
      class BranchAdminController
        attr_reader :readers, :out, :filename, :headers
        def initialize(action) = (@action, @headers = action, {})
        def params = { group_id: "12" }
        def action_name = @action
        def respond_to = (f = Fmt.new(FORMAT); yield f; f.ran&.call)
        def render(view = nil, text: nil, **) = (@out = text)
        def send_file(_, filename:) = (@filename = filename)
        def require(name) = name == "spreadsheet" || super
      end
      BranchAdminController::FORMAT = format
      c = BranchAdminController.new(action)
      c.send(:set_group)
      c.send(action)
      out = { "ids" => c.readers.map(&:id) }
      if format == "csv"
        out.merge!("csv" => CSV.parse(c.out), "filename" => c.headers["Content-Disposition"])
      elsif format == "xls"
        out.merge!("rows" => Spreadsheet::Workbook::ROWS, "filename" => c.filename)
      end
      index = File.read(File.join(legacy, "stnz/branch_admin_index.html.haml"))[/-@readers\.(sort .*?)\.each/, 1]
      email = File.read(File.join(legacy, "stnz/branch_admin_email.html.haml"))[/%p=(@readers\.map.*)$/, 1]
      @readers = c.readers
      out["sorted"] = begin; eval("@readers.#{index}").map(&:id); rescue => e; e.class.name; end
      out["bcc"] = eval(email).gsub("&lt;", "<").gsub("&gt;", ">") if action.start_with?("email")
      puts JSON.generate(out)
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, LEGACY, action, format, JSON.generate(READERS))
    assert status.success?, err
    JSON.parse(out)
  end

  def members
    READERS.map do |id, number, fore, sur, email, phone, address, groups, subs|
      l1, l2, city, province, country, postcode = address
      Member.new(reader: Subscriber.new(id:, membership_id: number, forename: fore, surname: sur, email:, phone:, group_ids: groups,
                                        post_line1: l1, post_line2: l2, post_city: city, post_province: province,
                                        post_country: country, postcode:),
                 subscriptions: subs.map do |sid, e, paid, cancelled, g|
                   Reports::Subscription.new(id: sid, begins_on: d(e) - 364, expires_on: d(e), paid_on: paid ? d(e) - 364 : nil,
                                             cancelled_on: cancelled ? d(e) : nil, group_ids: g)
                 end)
    end
  end

  def admin = GroupAdmin.new(organisation: Organisation.from_settings(ORG), group: GROUP)

  EMAIL_ACTIONS = { "index" => "email", "past_members" => "email_past_members", "last_year_members" => "email_last_year_members" }.freeze

  def test_each_list_matches_the_old_pages
    expected = { "index" => [41, 42, 46, 49], "past_members" => [43, 44, 45, 47], "last_year_members" => [43, 47] }
    GroupAdmin::LISTS.each do |list|
      old = old_page(list)
      new = admin.readers(list, members)
      assert_equal old["ids"], new.map(&:id), list
      assert_equal expected[list], new.map(&:id), list
      old_email = old_page(EMAIL_ACTIONS[list])
      assert_equal old_email["bcc"], admin.bcc(new), "#{list} email"
      if old["sorted"].is_a?(Array)
        assert_equal old["sorted"], admin.sorted(new).map(&:id), "#{list} order"
      else
        assert_equal "ArgumentError", old["sorted"], "the old page failed on 49, who has no surname"
        assert_equal [49, 46, 42, 41], admin.sorted(new).map(&:id)
      end
    end
  end

  def test_the_downloads_match_the_old_ones
    GroupAdmin::LISTS.each do |list|
      old, new = old_page(list, format: "csv"), admin.csv(list, admin.readers(list, members))
      assert_equal old["csv"].tap { _1.first[0] = "membership_id" }, new[:rows].map { |row| row.map { _1.nil? ? nil : _1.to_s } }, list
      old_name = old["filename"][/filename="(.*)"/, 1]
      assert_equal old_name.sub(/_[^_]*\z/, ""), new[:filename].sub(/_[^_]*\z/, ""), "the same name, apart from the time"
      assert new[:filename].end_with?(".csv")
      refute old_name.end_with?(".csv"), "the old name had no .csv"

      old, new = old_page(list, format: "xls"), admin.xls(admin.readers(list, members))
      assert_equal old["rows"].tap { _1[1][0] = "Membership_id" }, new[:rows].map { |row| row.map { _1.nil? ? nil : _1.to_s } }, list
      assert_equal old["filename"], new[:filename]
    end
    assert_equal ["N41", "Ann Smith", "ann@example.com", "07 123", "1 Main St\nHamilton 3200\nWaikato"], admin.csv("index", members.map(&:reader).first(1))[:rows][1]
  end

  def test_who_may_open_the_pages
    assert GroupAdmin.allowed?(7, secretary_reader_id: "7", access_reader_ids: nil)
    assert GroupAdmin.allowed?(9, secretary_reader_id: "7", access_reader_ids: "3, 9,10")
    refute GroupAdmin.allowed?(8, secretary_reader_id: "7", access_reader_ids: "3, 9")
    refute GroupAdmin.allowed?(1, secretary_reader_id: nil, access_reader_ids: "")
    refute GroupAdmin.allowed?(0, secretary_reader_id: nil, access_reader_ids: "x")
    assert_equal [3, 9, 7], GroupAdmin.admin_ids(secretary_reader_id: "7", access_reader_ids: "3, 9,7,")
    src = File.read(File.join(LEGACY, "stnz/branch_admin_controller.rb"))
    assert_includes src, "allowed_reader_ids = @group.homepage.try(:field, 'branch_admin_access_reader_ids').try(:content).to_s.split(',').map(&:to_i).compact"
    assert_includes src, "allowed_reader_ids << @group.homepage.field('secretary_reader_id').try(:content).to_i"
  end

  ROLES = ORG.merge("membership.group_roles" => "secretary = 219\npresident = 216\ncouncillor = 203\nnewsletter_editor = 214")

  def roles_admin = GroupAdmin.new(organisation: Organisation.from_settings(ROLES), group: GROUP)

  def test_the_edit_page_has_the_old_forms_fields
    form = File.read(File.join(LEGACY, "stnz/branch_admin_form.html.haml"))
    assert_equal form.scan(/f\.text_(?:field|area) :(\w+)/).flatten - ["email"], GroupAdmin::FIELDS,
                 "all but the email address, which members change themselves"
    assert_equal %w[receive_fft_newsletter is_newsletter_editor is_councillor is_president], form.scan(/f\.check_box :(\w+)/).flatten,
                 "the boxes the role boxes and the newsletter box replace"
    mixin = File.read(File.join(LEGACY, "nzffa/reader_mixin.rb"))
    assert_includes mixin, ":is_councillor => NzffaSettings.councillors_group_id", "one councillors group shared by every group"
    assert_includes File.read(File.join(LEGACY, "nzffa/branch_tags.rb")), "tag.locals.group.homepage.try(:field, role + '_reader_id')"
    assert_equal [RadiantMembershipManager::NewsletterChoices::Box.new(:newsletter, 211, false)],
                 RadiantMembershipManager::NewsletterChoices.new(organisation: Organisation.from_settings(ROLES.merge(
                   "membership.newsletter_group_id" => "211", "membership.non_members_group_id" => "255"))).boxes(:group_admin, [255])
  end

  def test_secretaries_edit_only_readers_on_their_lists
    old = File.read(File.join(LEGACY, "stnz/branch_admin_controller.rb"))
    assert_includes old, "@reader = Reader.find_by_nzffa_membership_id(params[:nzffa_membership_id])", "the old page found any reader"
    assert_includes old, "@reader.save(false)", "and saved without validation"
    assert admin.editable?(41, members), "a current member"
    assert admin.editable?(43, members), "a past member"
    assert admin.editable?(47, members), "last year's"
    refute admin.editable?(48, members), "another group's past member"
    refute admin.editable?(99, members)
  end

  def test_role_boxes
    fields = { "president_reader_id" => "41", "secretary_reader_id" => " 46 ", "councillor_reader_id" => "" }
    assert_equal [["secretary", 219, false], ["president", 216, true], ["councillor", 203, false], ["newsletter_editor", 214, false]],
                 roles_admin.role_boxes(41, fields, current: true).map { [_1.field, _1.group_id, _1.ticked] }
    assert roles_admin.role_boxes(46, fields, current: true).first.ticked
    assert_empty admin.role_boxes(41, fields, current: true), "no roles without the setting"
  end

  def test_saving_the_role_boxes
    fields = { "president_reader_id" => "41", "secretary_reader_id" => "46" }
    c = roles_admin.update_roles(43, %w[president councillor], by_secretary: true, current: true, page_fields: fields)
    assert_equal({ "president_reader_id" => "43", "councillor_reader_id" => "43" }, c.page_fields)
    assert_equal({ 43 => [216, 203] }, c.join)
    assert_equal({ 41 => [216] }, c.leave, "the old president leaves the presidents group")

    c = roles_admin.update_roles(43, %w[president], by_secretary: true, current: true, page_fields: fields, holders: { "president" => [41] })
    assert_equal({}, c.leave, "unless they're president of another group")

    c = roles_admin.update_roles(41, [], by_secretary: true, current: true, page_fields: fields)
    assert_equal [{ "president_reader_id" => nil }, {}, { 41 => [216] }], [c.page_fields, c.join, c.leave]
    c = roles_admin.update_roles(41, [], by_secretary: true, current: true, page_fields: fields, holders: { "president" => [41] })
    assert_equal({}, c.leave)

    c = roles_admin.update_roles(46, [], by_secretary: true, current: true, page_fields: fields)
    assert_equal [{}, {}, {}], [c.page_fields, c.join, c.leave], "a secretary can't untick themselves"
    c = roles_admin.update_roles(43, %w[secretary], by_secretary: true, current: true, page_fields: fields)
    assert_equal [{ "secretary_reader_id" => "43" }, { 43 => [219] }, { 46 => [219] }], [c.page_fields, c.join, c.leave],
                 "but can name a successor, who then has the pages"
    assert GroupAdmin.allowed?(43, secretary_reader_id: c.page_fields["secretary_reader_id"], access_reader_ids: nil)

    c = roles_admin.update_roles(41, %w[president], by_secretary: true, current: true, page_fields: fields)
    assert_equal [{}, {}, {}], [c.page_fields, c.join, c.leave], "nothing changed"
  end

  def test_only_current_members_are_given_roles
    assert roles_admin.current?(41, members)
    [43, 47, 48, 99].each { |id| refute roles_admin.current?(id, members), id }

    fields = { "president_reader_id" => "43", "secretary_reader_id" => "46" }
    assert_equal ["president"], roles_admin.role_boxes(43, fields, current: false).map(&:field), "only the role they still hold"
    assert_empty roles_admin.role_boxes(47, fields, current: false)
    c = roles_admin.update_roles(47, %w[president secretary], page_fields: fields, by_secretary: true, current: false)
    assert_equal [{}, {}, {}], [c.page_fields, c.join, c.leave]
    c = roles_admin.update_roles(43, %w[president secretary], page_fields: fields, by_secretary: true, current: false)
    assert_equal [{}, {}, {}], [c.page_fields, c.join, c.leave]
    c = roles_admin.update_roles(43, [], page_fields: fields, by_secretary: true, current: false)
    assert_equal [{ "president_reader_id" => nil }, {}, { 43 => [216] }], [c.page_fields, c.join, c.leave]
  end

  def test_only_the_secretary_hands_on_the_role_and_names_group_admins
    fields = { "secretary_reader_id" => "46", "group_admin_access_reader_ids" => "3, 9,9,x" }
    assert roles_admin.secretary?(46, fields)
    refute roles_admin.secretary?(9, fields)
    c = roles_admin.update_roles(9, %w[secretary president], page_fields: fields, current: true, by_secretary: false)
    assert_equal({ "president_reader_id" => "9" }, c.page_fields)

    save = ->(id, ticked, current: true, by_secretary: true) { roles_admin.update_access(id, ticked, page_fields: fields, current:, by_secretary:) }
    assert_equal({ "group_admin_access_reader_ids" => "3, 9, 41" }, save[41, true])
    assert_equal({ "group_admin_access_reader_ids" => "3" }, save[9, false])
    assert_equal({ "group_admin_access_reader_ids" => "3" }, save[9, false, current: false], "a past member can be taken off")
    [[41, true, { by_secretary: false }], [9, false, { by_secretary: false }], [41, true, { current: false }], [9, true, {}], [41, false, {}]]
      .each { |id, ticked, how| assert_equal({}, save.call(id, ticked, **how), [id, ticked, how]) }
    assert roles_admin.on_access_list?(3, fields)
    refute roles_admin.on_access_list?(46, fields), "the secretary needn't be on it"
  end

  def test_the_group_roles_setting_is_checked
    errors = Organisation.errors(ORG.merge("membership.group_roles" => "President = 216"))
    assert_includes errors.map(&:first), "membership.group_roles"
    assert_empty Organisation.errors(ROLES).select { _1.first == "membership.group_roles" }
    assert_equal({ "secretary" => 219, "president" => 216, "councillor" => 203, "newsletter_editor" => 214 },
                 Organisation.from_settings(ROLES).group_roles)
  end

  # STNZ's president is named on the group's home page, in no reader group.
  def test_a_role_with_no_reader_group
    settings = ORG.merge("membership.group_roles" => "secretary = 219\npresident\n")
    assert_empty Organisation.errors(settings).select { _1.first == "membership.group_roles" }
    refute_empty Organisation.errors(settings.merge("membership.group_roles" => "president =")).select { _1.first == "membership.group_roles" }
    assert_equal({ "secretary" => 219, "president" => nil }, Organisation.from_settings(settings).group_roles)

    rules = GroupAdmin.new(organisation: Organisation.from_settings(settings), group: GROUP)
    c = rules.update_roles(43, %w[president], by_secretary: true, current: true, page_fields: { "president_reader_id" => "41" })
    assert_equal [{ "president_reader_id" => "43" }, {}, {}], [c.page_fields, c.join, c.leave]
    c = rules.update_roles(41, [], by_secretary: true, current: true, page_fields: { "president_reader_id" => "41" })
    assert_equal [{ "president_reader_id" => nil }, {}, {}], [c.page_fields, c.join, c.leave]
  end

  def test_the_placeholder_domain_is_a_setting
    plain = GroupAdmin.new(organisation: Organisation.from_settings(ORG.merge("membership.placeholder_email_domain" => nil)), group: GROUP)
    assert_includes plain.bcc(plain.readers("index", members)), "1234@nzffa.org.nz"
    assert_raises(ArgumentError) { admin.readers("other", members) }
  end
end
