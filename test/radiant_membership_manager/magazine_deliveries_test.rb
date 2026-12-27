require "test_helper"
require "json"
require "open3"
require "rbconfig"

class MagazineDeliveriesTest < Minitest::Test
  include MembershipFixtures

  OLD = File.expand_path("../legacy/nzffa", __dir__)
  SNAIL = File.expand_path("../legacy/snail/lib", __dir__)
  Subscriber = Reports::Subscriber
  Sub = Reports::Subscription

  ORG = { "membership.own_member_numbers?" => "true", "membership.member_id_label" => "Membership ID",
          "membership.name" => "New Zealand Farm Forestry Association Inc.", "membership.short_name" => "NZFFA",
          "membership.website" => "https://www.nzffa.org.nz", "membership.sender_email" => "noreply@nzffa.org.nz", "membership.secretary_group_id" => "219",
          "membership.features.magazine?" => "true", "membership.magazine.name" => "Tree Grower Magazine",
          "membership.magazine.member_price" => "58", "membership.magazine.member_account_code" => "4-1700",
          "membership.reports.group_columns" => "indigenous_group_member = 209" }.freeze

  # Readers: id, member number, forename, surname, address parts
  # (line 1, line 2, city, province, country, postcode), group ids.
  READERS = [
    [11, "1001", "Jo", "Bloggs", ["12 Rata St", nil, "Wellington", nil, "New Zealand", "6011"], [80]],
    [12, "1002", "Aroha", "Ngata", ["RD 3", "Ruatoria", "Gisborne", nil, "New Zealand", "4083"], [80, 209]],
    [13, "1003", "Sam", "Lee", ["4 Gum Rd", nil, "Perth", "WA", "Australia", "6000"], [81]],
    [14, "1004", "Kim", "O'Neil", ["9 Rue X", nil, "Lyon", nil, "France", "69001"], []],
    [15, "1005", "Pat", "Smith, Jr", ["1 \"Quoted\" Lane", nil, "Nelson", nil, "", "7010"], [209]]
  ].freeze

  # Subscriptions, all active: reader id (nil: deleted), magazine, copies.
  SUBS = [[11, true, 1], [12, true, 2], [13, true, 1], [14, false, 1], [15, true, 3], [nil, true, 1], [11, true, 1]].freeze

  # Runs the old deliveries action, with the subscriptions above as the
  # active ones and real Snail addresses, and returns its CSV and headers.
  def old_report
    script = <<~'RUBY'
      require "json"
      $LOAD_PATH.unshift(ARGV[1])
      require "snail"
      readers, subs = JSON.parse(ARGV[2]), JSON.parse(ARGV[3])
      require "date"
      module Admin; end
      class AdminController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        def headers = (@headers ||= {})
        def render(text:) = @text = text
        attr_reader :text
      end
      Reader = Struct.new(:id, :nzffa_membership_id, :forename, :surname, :post_line1, :post_line2, :post_city,
                          :post_province, :post_country, :postcode, :group_ids) do
        def postal_address = Snail.new(line_1: post_line1, line_2: post_line2, city: post_city, region: post_province,
                                       postal_code: postcode, country: post_country)
      end
      BY_ID = readers.to_h { |id, num, fore, sur, addr, groups| [id, Reader.new(id, num, fore, sur, *addr, groups)] }
      Sub = Struct.new(:reader_id, :receive_tree_grower_magazine, :nz_tree_grower_copies) do
        def reader = BY_ID[reader_id]
      end
      class Subscription
        def self.active = self
        def self.find(_, conditions:) = SUBS.select { |s| s.receive_tree_grower_magazine == conditions.fetch("receive_tree_grower_magazine") }
      end
      SUBS = subs.map { |r, m, c| Sub.new(r, m, c) }
      load File.join(ARGV[0], "admin_reports_controller.rb")
      c = Admin::ReportsController.new
      c.deliveries
      puts JSON.generate("csv" => c.text, "disposition" => c.headers["Content-Disposition"])
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, SNAIL, JSON.generate(READERS), JSON.generate(SUBS))
    assert status.success?, err
    JSON.parse(out)
  end

  # The same readers for the port, with the address as the reader
  # extension formats it (worked out with the same Snail copy).
  def subscribers
    addresses = snail_addresses
    READERS.to_h do |id, num, fore, sur, (l1, l2, city, prov, country, code), groups|
      [id, Subscriber.new(id:, membership_id: num, forename: fore, surname: sur, postal_address: addresses.fetch(id.to_s),
                          post_line1: l1, post_line2: l2, post_city: city, post_province: prov, post_country: country,
                          postcode: code, group_ids: groups)]
    end
  end

  def snail_addresses
    script = <<~'RUBY'
      require "json"
      $LOAD_PATH.unshift(ARGV[0])
      require "snail"
      puts JSON.generate(JSON.parse(ARGV[1]).to_h { |id, _, _, _, (l1, l2, city, prov, country, code), _|
        [id, Snail.new(line_1: l1, line_2: l2, city:, region: prov, postal_code: code, country:).to_s] })
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, SNAIL, JSON.generate(READERS))
    assert status.success?, err
    JSON.parse(out)
  end

  def today = d("2026-12-13")

  def subscriptions
    by_id = subscribers
    SUBS.map do |reader_id, magazine, copies|
      Sub.new(begins_on: d("2026-01-01"), expires_on: d("2026-12-31"), paid_on: d("2025-12-20"), magazine:, copies:,
              subscriber: by_id[reader_id])
    end
  end

  def report = MagazineDeliveries.new(organisation: Organisation.from_settings(ORG))

  def test_the_same_report_as_nzffas
    old = CSV.parse(old_report["csv"])
    new = CSV.parse(report.csv(subscriptions, on: today))
    assert_equal old.first.map { _1 == "nzffa_membership_id" ? "membership_id" : _1 }, new.first, "only the member number's heading is renamed"
    assert_equal old.drop(1), new.drop(1)
    assert_equal 5, new.size - 1, "a deleted reader is left out; a reader with two subscriptions appears twice"
    assert_includes new, ["15", "1005", "Pat", "Smith, Jr", "1 \"Quoted\" Lane\nNelson   7010", "1 \"Quoted\" Lane", nil, "Nelson", nil,
                          "", "7010", "3", "true"]
  end

  def test_the_file_name_now_ends_in_csv
    assert_equal %(attachment; filename="nzffa_tree_grower_magazine_deliveries_#{Date.today}".csv), old_report["disposition"]
    assert_equal "nzffa_tree_grower_magazine_deliveries_2026-12-13.csv", report.filename(on: today)
  end

  # The old Subscription.active scope, as the copy has it; due? ports it.
  def test_the_active_scope_ported_from_its_conditions
    old = File.read(File.join(OLD, "subscription.rb"))
    assert_includes old, %(conditions: ['begins_on <= ? AND expires_on >= ? AND cancelled_on IS NULL AND orders.paid_on > "2001-01-01"',  Date.today, Date.today, ])
    base = { begins_on: d("2026-01-01"), expires_on: d("2026-12-31"), paid_on: d("2025-12-20"), magazine: true }
    assert MagazineDeliveries.due?(Sub.new(**base), on: today)
    assert MagazineDeliveries.due?(Sub.new(**base), on: d("2026-01-01")), "the first day"
    assert MagazineDeliveries.due?(Sub.new(**base), on: d("2026-12-31")), "the last day"
    refute MagazineDeliveries.due?(Sub.new(**base), on: d("2027-01-01")), "expired"
    refute MagazineDeliveries.due?(Sub.new(**base), on: d("2025-12-31")), "not begun"
    refute MagazineDeliveries.due?(Sub.new(**base, cancelled_on: d("2026-06-01")), on: today), "cancelled"
    refute MagazineDeliveries.due?(Sub.new(**base, paid_on: nil), on: today), "unpaid"
    refute MagazineDeliveries.due?(Sub.new(**base, paid_on: d("2001-01-01")), on: today), "paid on the placeholder date"
    refute MagazineDeliveries.due?(Sub.new(**base, magazine: false), on: today), "no magazine"
  end

  def test_inactive_subscriptions_are_left_out
    subs = subscriptions
    subs[0] = subs[0].with(cancelled_on: d("2026-06-01"))
    assert_equal 4, report.rows(subs, on: today).size - 1
  end

  def test_another_organisation
    org = Organisation.from_settings(ORG.merge("membership.short_name" => "Example Trust", "membership.magazine.name" => "The Grove",
                                               "membership.reports.group_columns" => nil))
    r = MagazineDeliveries.new(organisation: org)
    assert_equal ["id", "membership_id", *MagazineDeliveries::COLUMNS], r.headers, "no extra columns unless set"
    assert_equal "example_trust_the_grove_deliveries_2026-12-13.csv", r.filename(on: today)
    two = MagazineDeliveries.new(organisation: org, group_columns: { "board" => 1, "school" => 2 })
    assert_equal %w[true false], two.rows([subscriptions.first.with(subscriber: subscribers[11].with(group_ids: [1]))], on: today).last.last(2)
  end

  def test_the_group_columns_setting_is_checked
    assert_empty Organisation.errors(ORG.merge("membership.reports.group_columns" => "a = 1\n\n b c =22 "))
    errors = Organisation.errors(ORG.merge("membership.reports.group_columns" => "indigenous 209")).to_h
    assert_match "heading and group id", errors["membership.reports.group_columns"]
    refute_empty Organisation.errors(ORG.merge("membership.reports.group_columns" => "= 3"))
    assert_equal({ "a" => 1, "b c" => 22 }, Organisation.from_settings(ORG.merge("membership.reports.group_columns" => "a = 1\n b c =22")).report_group_columns)
  end
end
