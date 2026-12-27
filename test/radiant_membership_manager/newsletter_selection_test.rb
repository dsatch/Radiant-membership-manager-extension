require "test_helper"
require "json"
require "open3"
require "rbconfig"

class NewsletterSelectionTest < Minitest::Test
  include MembershipFixtures

  OLD = File.expand_path("../legacy/nzffa", __dir__)
  Subscriber = Reports::Subscriber

  ORG = { "membership.own_member_numbers?" => "true", "membership.member_id_label" => "Membership ID",
          "membership.name" => "New Zealand Farm Forestry Association Inc.", "membership.short_name" => "NZFFA",
          "membership.website" => "https://www.nzffa.org.nz", "membership.sender_email" => "noreply@nzffa.org.nz", "membership.secretary_group_id" => "219",
          "membership.reports.newsletter_group_id" => "211",
          "membership.reports.newsletter_target_group_ids" => "232, 237,255" }.freeze

  # Readers, in name order as the reader extension lists them: id, member
  # number, forename, surname, email, group ids.
  READERS = [
    [21, "2001", "Aroha", "Ngata", "aroha@example.org", [211, 232]],    # newsletter and NZFFA member
    [22, "2002", "Bea", "Smith, Jr", "bea@example.org", [211]],         # newsletter only
    [23, "2003", "Cam", "O'Neil", nil, [211, 237, 255]],                # two target groups, no email
    [24, "2004", "Dee", "Lee", "dee@example.org", [232, 237]],          # targets but not the newsletter
    [25, nil, "Eli", "\"Quoted\"", "eli@example.org", [255, 211, 80]],  # no member number
    [26, "2006", "Fay", "Wong", "fay@example.org", []]
  ].freeze

  # Runs the old action with Group.find and the readers stubbed: the
  # newsletter group's readers are those in group 211, in the order above.
  def old_report
    script = <<~'RUBY'
      require "json"
      require "csv"
      module Admin; end
      class AdminController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        def headers = (@headers ||= {})
        def render(text:) = @text = text
        attr_reader :text
      end
      class Group
        attr_reader :id
        def initialize(id) = @id = id
        def self.find(id) = (@all ||= {})[id] ||= new(id)
        def readers = READERS.select { |r| r.group_ids.include?(id) }
      end
      Reader = Struct.new(:id, :nzffa_membership_id, :forename, :surname, :email, :group_ids) do
        def groups = group_ids.map { |g| Group.find(g) }
      end
      READERS = JSON.parse(ARGV[1]).map { |row| Reader.new(*row) }
      load File.join(ARGV[0], "admin_reports_controller.rb")
      c = Admin::ReportsController.new
      c.national_newsletter_members_selection
      puts JSON.generate("csv" => c.text, "disposition" => c.headers["Content-Disposition"])
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, JSON.generate(READERS))
    assert status.success?, err
    JSON.parse(out)
  end

  def readers = READERS.map { |id, num, fore, sur, email, groups| Subscriber.new(id:, membership_id: num, forename: fore, surname: sur, email:, group_ids: groups) }
  def report(settings = ORG) = NewsletterSelection.new(organisation: Organisation.from_settings(settings))

  def test_the_same_report_as_nzffas
    old = CSV.parse(old_report["csv"])
    new = CSV.parse(report.csv(readers))
    assert_equal old.first.map { _1 == "nzffa_membership_id" ? "membership_id" : _1 }, new.first, "only the member number's heading is renamed"
    assert_equal old.drop(1), new.drop(1)
    assert_equal %w[21 23 25], new.drop(1).map(&:first)
  end

  def test_the_old_groups_and_file_name
    old = File.read(File.join(OLD, "admin_reports_controller.rb"))
    assert_includes old, "Group.find(211).readers"
    assert_includes old, "[Group.find(232), Group.find(237), Group.find(255)]"
    assert_equal 'attachment; filename="newsletter_readers_intersect_past_member_or_nzffa_member_or_small_scale_owner".csv',
                 old_report["disposition"]
    assert_equal "nzffa_newsletter_selection_2026-12-14.csv", report.filename(on: d("2026-12-14"))
  end

  def test_readers_outside_the_newsletter_group_are_left_out_even_if_given
    r = report
    refute r.selected?(Subscriber.new(id: 1, group_ids: [232, 237]))
    assert r.selected?(Subscriber.new(id: 1, group_ids: [255, 211]))
  end

  def test_settings
    o = Organisation.from_settings(ORG)
    assert_equal({ group_id: 211, target_group_ids: [232, 237, 255] }, o.newsletter_selection_settings)
    assert_nil Organisation.from_settings(ORG.merge("membership.reports.newsletter_group_id" => nil,
                                                    "membership.reports.newsletter_target_group_ids" => nil)).newsletter_selection_settings
    errors = Organisation.errors(ORG.merge("membership.reports.newsletter_target_group_ids" => "")).to_h
    assert_match "when the other newsletter selection setting is set", errors["membership.reports.newsletter_target_group_ids"]
    errors = Organisation.errors(ORG.merge("membership.reports.newsletter_group_id" => "news", "membership.reports.newsletter_target_group_ids" => "1, x")).to_h
    assert_match "whole number", errors["membership.reports.newsletter_group_id"]
    assert_match "separated by commas", errors["membership.reports.newsletter_target_group_ids"]
    assert_raises(ArgumentError) { NewsletterSelection.new(organisation: Organisation.from_settings(ORG.merge("membership.reports.newsletter_group_id" => nil, "membership.reports.newsletter_target_group_ids" => nil))) }
  end

  def test_another_organisation
    o = Organisation.from_settings(ORG.merge("membership.short_name" => "Example Trust", "membership.reports.newsletter_group_id" => "5",
                                             "membership.reports.newsletter_target_group_ids" => "7"))
    r = NewsletterSelection.new(organisation: o)
    rows = r.rows([Subscriber.new(id: 1, forename: "A", group_ids: [5, 7]), Subscriber.new(id: 2, group_ids: [5])])
    assert_equal [1], rows.drop(1).map(&:first)
    assert_equal "example_trust_newsletter_selection_2026-12-14.csv", r.filename(on: d("2026-12-14"))
  end
end
