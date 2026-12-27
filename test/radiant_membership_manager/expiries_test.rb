require "test_helper"
require "json"
require "open3"
require "rbconfig"

class ExpiriesTest < Minitest::Test
  include MembershipFixtures

  OLD = File.expand_path("../legacy/nzffa", __dir__)
  SNAIL = File.expand_path("../legacy/snail/lib", __dir__)
  Subscriber = Reports::Subscriber
  Sub = Reports::Subscription

  ORG = { "membership.own_member_numbers?" => "true", "membership.member_id_label" => "Membership ID",
          "membership.name" => "New Zealand Farm Forestry Association Inc.", "membership.short_name" => "NZFFA",
          "membership.website" => "https://www.nzffa.org.nz", "membership.sender_email" => "noreply@nzffa.org.nz", "membership.secretary_group_id" => "219",
          "membership.features.magazine?" => "true", "membership.magazine.member_price" => "58",
          "membership.magazine.member_account_code" => "4-1700",
          "membership.reports.group_columns" => "indigenous_group_member = 209" }.freeze

  # Readers: id, member number, forename, surname, address parts
  # (line 1, line 2, city, province, country, postcode), phone, mobile,
  # group ids.
  READERS = [
    [11, "1001", "Jo", "Bloggs", ["12 Rata St", nil, "Wellington", nil, "New Zealand", "6011"], "04 555 0101", nil, [80]],
    [12, "1002", "Aroha", "Ngata", ["RD 3", "Ruatoria", "Gisborne", nil, "New Zealand", "4083"], nil, "021 555 0102", [209]],
    [13, "1003", "Sam", "Lee", ["4 Gum Rd", nil, "Perth", "WA", "Australia", "6000"], "+61 8 5555 0103", nil, []],
    [14, "1004", "Kim", "O'Neil", ["9 Rue X", nil, "Lyon", nil, "France", "69001"], nil, nil, []],
    [15, "1005", "Pat", "Smith, Jr", ["1 \"Quoted\" Lane", nil, "Nelson", nil, "", "7010"], "03 555 0105", "027 555 0105", [209]],
    [16, "1006", "Lee", "Wong", ["5 Kauri Rd", nil, "Whangarei", nil, "New Zealand", "0110"], nil, nil, []]
  ].freeze

  # Subscriptions, with days relative to today: reader id (nil: deleted),
  # begins, expires, paid (nil: unpaid), cancelled (nil: not), magazine,
  # copies.
  SUBS = [
    [11, -375, -10, -380, nil, true, 1],     # expired ten days ago: listed
    [11, -560, -200, -565, nil, true, 2],    # and an earlier one: listed again
    [12, -395, -30, -400, nil, true, 1],     # expired, but renewed:
    [12, -29, 300, -30, nil, true, 1],       #   not listed
    [13, -730, :year_ago, -735, nil, false, 1], # expired exactly a year ago: not listed
    [13, -365, :year_ago_plus_1, -370, nil, false, 3], # a day later: listed, copies though no magazine
    [14, -365, 0, -370, nil, true, 1],       # expires today: not listed
    [15, -300, -5, nil, -100, true, 1],      # cancelled and unpaid: listed
    [nil, -300, -3, -305, nil, true, 1],     # reader deleted: not listed
    [16, -400, -40, -405, nil, true, 1],     # expired, and
    [16, -10, 355, nil, nil, true, 1]        #   an unpaid renewal isn't active: listed
  ].freeze

  def today = Date.today

  def day(n)
    case n
    when :year_ago then today.prev_year
    when :year_ago_plus_1 then today.prev_year + 1
    else today + n
    end
  end

  def dated_subs = SUBS.map { |r, b, e, p, c, m, n| [r, day(b).iso8601, day(e).iso8601, p && day(p).iso8601, c && day(c).iso8601, m, n] }

  # Runs the old expiries action, with real Snail addresses. Its two
  # queries are emulated in Ruby from their conditions (pinned below):
  # MySQL compares a date with 1.year.ago's time as midnight that day.
  def old_report
    script = <<~'RUBY'
      require "json"
      require "date"
      require "active_support"
      require "active_support/core_ext"
      $LOAD_PATH.unshift(ARGV[1])
      require "snail"
      readers, subs = JSON.parse(ARGV[2]), JSON.parse(ARGV[3])
      module Admin; end
      class AdminController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        def headers = (@headers ||= {})
        def render(text:) = @text = text
        attr_reader :text
      end
      Reader = Struct.new(:id, :nzffa_membership_id, :forename, :surname, :post_line1, :post_line2, :post_city,
                          :post_province, :post_country, :postcode, :phone, :mobile, :group_ids) do
        def postal_address = Snail.new(line_1: post_line1, line_2: post_line2, city: post_city, region: post_province,
                                       postal_code: postcode, country: post_country)
      end
      BY_ID = readers.to_h { |id, num, fore, sur, addr, ph, mob, groups| [id, Reader.new(id, num, fore, sur, *addr, ph, mob, groups)] }
      Sub = Struct.new(:reader_id, :begins_on, :expires_on, :paid_on, :cancelled_on, :receive_tree_grower_magazine, :nz_tree_grower_copies) do
        def reader = BY_ID[reader_id]
      end
      SUBS = subs.map { |r, b, e, p, c, m, n| Sub.new(r, Date.parse(b), Date.parse(e), p && Date.parse(p), c && Date.parse(c), m, n) }
      class Subscription
        # 'expires_on < ? and expires_on > ?', Date.today, 1.year.ago
        def self.find(_, conditions:)
          _, before, after = conditions
          SUBS.select { |s| s.expires_on < before && s.expires_on.to_time > after }
        end
        # active.find_by_reader_id(reader.id): begins_on <= today, expires_on >= today,
        # cancelled_on IS NULL, orders.paid_on > "2001-01-01"
        def self.active_subscription_for(reader)
          t = Date.today
          SUBS.select { |s| s.reader_id == reader.id && s.begins_on <= t && s.expires_on >= t && s.cancelled_on.nil? &&
                            s.paid_on && s.paid_on > Date.new(2001, 1, 1) }.last
        end
      end
      load File.join(ARGV[0], "admin_reports_controller.rb")
      c = Admin::ReportsController.new
      c.expiries
      puts JSON.generate("csv" => c.text, "disposition" => c.headers["Content-Disposition"])
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, SNAIL, JSON.generate(READERS), JSON.generate(dated_subs))
    assert status.success?, err
    JSON.parse(out)
  end

  def snail_addresses
    script = <<~'RUBY'
      require "json"
      $LOAD_PATH.unshift(ARGV[0])
      require "snail"
      puts JSON.generate(JSON.parse(ARGV[1]).to_h { |id, _, _, _, (l1, l2, city, prov, country, code), *|
        [id, Snail.new(line_1: l1, line_2: l2, city:, region: prov, postal_code: code, country:).to_s] })
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, SNAIL, JSON.generate(READERS))
    assert status.success?, err
    JSON.parse(out)
  end

  def subscribers
    addresses = snail_addresses
    READERS.to_h do |id, num, fore, sur, (l1, l2, city, prov, country, code), phone, mobile, groups|
      [id, Subscriber.new(id:, membership_id: num, forename: fore, surname: sur, postal_address: addresses.fetch(id.to_s),
                          post_line1: l1, post_line2: l2, post_city: city, post_province: prov, post_country: country,
                          postcode: code, phone:, mobile:, group_ids: groups)]
    end
  end

  def subscriptions
    by_id = subscribers
    dated_subs.map do |r, b, e, p, c, m, n|
      Sub.new(begins_on: Date.parse(b), expires_on: Date.parse(e), paid_on: p && Date.parse(p),
              cancelled_on: c && Date.parse(c), magazine: m, copies: n, subscriber: by_id[r])
    end
  end

  def report(settings = ORG) = Expiries.new(organisation: Organisation.from_settings(settings))

  def test_the_same_report_as_nzffas
    old = CSV.parse(old_report["csv"])
    new = CSV.parse(report.csv(subscriptions, on: today))
    assert_equal old.first.map { _1 == "nzffa_membership_id" ? "membership_id" : _1 }, new.first, "only the member number's heading is renamed"
    assert_equal old.drop(1), new.drop(1)
    assert_equal [%w[11 1001], %w[11 1001], %w[13 1003], %w[15 1005], %w[16 1006]], new.drop(1).map { _1.first(2) }
    assert_equal "3", new.find { _1.first == "13" }[14], "copies, though no magazine, as before"
  end

  def test_the_conditions_are_the_old_ones
    old = File.read(File.join(OLD, "admin_reports_controller.rb"))
    assert_includes old, "Subscription.find(:all, :conditions => ['expires_on < ? and expires_on > ?', Date.today, 1.year.ago])"
    assert_includes old, "s.reader.present? and Subscription.active_subscription_for(s.reader).blank?"
    assert_includes File.read(File.join(OLD, "subscription.rb")), "active.find_by_reader_id(reader.id, :order => 'id desc')"
  end

  def test_the_window_around_leap_days
    on = d("2028-02-29")
    assert Expiries.expired_in_the_past_year?(Sub.new(begins_on: d("2027-01-01"), expires_on: d("2027-03-01")), on:)
    refute Expiries.expired_in_the_past_year?(Sub.new(begins_on: d("2027-01-01"), expires_on: d("2027-02-28")), on:)
  end

  def test_the_file_name_now_ends_in_csv
    assert_equal %(attachment; filename="subscription_expiries_3_months_to_#{Date.today}".csv), old_report["disposition"]
    assert_equal "nzffa_subscription_expiries_year_to_2026-12-13.csv", report.filename(on: d("2026-12-13"))
  end

  def test_no_copies_column_without_the_magazine
    r = report(ORG.merge("membership.features.magazine?" => "false", "membership.reports.group_columns" => nil))
    assert_equal ["id", "membership_id", *Expiries::COLUMNS], r.headers
    assert_equal r.headers.size, r.rows(subscriptions, on: today).last.size
  end
end
