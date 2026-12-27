require "test_helper"
require "json"
require "open3"
require "rbconfig"

class AllocationsTest < Minitest::Test
  include MembershipFixtures

  OLD = File.expand_path("../legacy/nzffa", __dir__)
  Order = Allocations::Order
  Line = Allocations::Line

  ORG = { "membership.own_member_numbers?" => "true", "membership.member_id_label" => "Membership ID",
          "membership.name" => "New Zealand Farm Forestry Association Inc.", "membership.short_name" => "NZFFA",
          "membership.website" => "https://www.nzffa.org.nz", "membership.sender_email" => "noreply@nzffa.org.nz", "membership.secretary_group_id" => "219" }.freeze

  # Orders: id, subscription id, paid on (nil: unpaid), payment method,
  # member number (nil: no reader), subscription begins and expires (nil:
  # no subscription), and lines as [id, kind, particular, amount].
  ORDERS = [
    [205, 65, "2026-03-02", "Online", "1001", "2026-04-01", "2027-03-31",
     [[512, "admin_levy", "Admin levy", "35.00"], [511, "branch_levy", "Branch levy: Wellington", "20.00"]]],
    [201, 61, "2026-01-15", "Direct Credit", "1002", "2026-01-01", "2026-12-31",
     [[501, "levy", "Full membership", "84.50"], [502, "extra", "Research fund contribution, \"thanks\"", "10"],
      [503, "nz_tree_grower_magazine_within_new_zealand", "2x NZ Tree Grower (2)", "0.00"], [504, "casual_member_fft_marketplace_membership", nil, nil]]],
    [202, 62, nil, nil, "1003", "2026-01-01", "2026-12-31", [[505, "levy", "Unpaid", "49.50"]]],
    [203, 63, "2026-02-01", "Direct Credit", "1004", "2026-01-01", "2026-12-31", [[506, "refund", "Refund, branch levy", "-12.50"]]],
    [204, 64, "2026-01-02", "Cheque", nil, "2025-07-01", "2026-06-30", [[507, "levy", "Reader deleted", "80.00"]]],
    [206, 66, "2026-02-20", "NoCharge", "1005", "2026-01-01", "2026-12-31", []]
  ].freeze

  # Runs the old action with NZFFA's own Order and OrderLine on stubbed
  # ActiveRecord: the query, paid orders by id, is emulated from its
  # conditions (pinned below), and order.order_lines from the lines by id,
  # as the database returned them.
  def old_report(orders = ORDERS)
    script = <<~'RUBY'
      require "json"
      require "csv"
      require "date"
      require "bigdecimal"
      require "active_support"
      require "active_support/core_ext"
      module ActiveRecord; class Base
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        def self.delegate(*names, to:) = names.each { |n| define_method(n) { |*a| send(to).send(n, *a) } }
      end; end
      NzffaSettings = Struct.new(:admin_levy).new(0)
      module Admin; end
      class AdminController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        def headers = (@headers ||= {})
        def render(text:) = @text = text
        attr_reader :text
      end
      load File.join(ARGV[0], "order.rb")
      load File.join(ARGV[0], "order_line.rb")
      Reader = Struct.new(:nzffa_membership_id)
      Sub = Struct.new(:reader, :begins_on, :expires_on)
      class Order
        attr_accessor :id, :subscription_id, :paid_on, :payment_method, :subscription, :order_lines
        def reader = subscription.reader # delegate :reader, to: :subscription
        def self.find(_, conditions:, order:)
          raise "unexpected query" unless conditions == "paid_on IS NOT NULL" && order == "id asc"
          ORDERS.reject { |o| o.paid_on.nil? }.sort_by(&:id)
        end
      end
      class OrderLine
        attr_accessor :id, :kind, :particular, :amount, :order
      end
      ORDERS = JSON.parse(ARGV[1]).map do |id, sub, paid, method, num, begins, expires, lines|
        Order.allocate.tap do |o|
          o.id, o.subscription_id, o.payment_method = id, sub, method
          o.paid_on = paid && Date.parse(paid)
          o.subscription = begins ? Sub.new(num && Reader.new(num), Date.parse(begins), Date.parse(expires)) : nil
          o.order_lines = lines.sort_by(&:first).map do |lid, kind, particular, amount|
            OrderLine.allocate.tap { |l| l.id, l.kind, l.particular, l.amount, l.order = lid, kind, particular, amount && BigDecimal(amount), o }
          end
        end
      end
      load File.join(ARGV[0], "admin_reports_controller.rb")
      c = Admin::ReportsController.new
      c.allocations
      puts JSON.generate("csv" => c.text, "disposition" => c.headers["Content-Disposition"])
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, JSON.generate(orders))
    return err unless status.success?
    JSON.parse(out)
  end

  def orders
    ORDERS.map do |id, sub, paid, method, num, begins, expires, lines|
      Order.new(id:, subscription_id: sub, paid_on: paid && d(paid), payment_method: method, membership_id: num,
                subscription_begins_on: begins && d(begins), subscription_expires_on: expires && d(expires),
                lines: lines.map { |lid, kind, particular, amount| Line.new(id: lid, kind:, particular:, amount: amount && BigDecimal(amount)) })
    end
  end

  def report = Allocations.new(organisation: Organisation.from_settings(ORG))

  def test_the_same_report_as_nzffas
    old = CSV.parse(old_report["csv"])
    new = CSV.parse(report.csv(orders))
    assert(old.all? { _1[9] == _1[10] }, "the old report's 10th and 11th columns are the same")
    old = old.map { _1.dup.tap { |row| row.delete_at(10) } }
    assert_equal old.first.map { _1 == "nzffa_member_id" ? "membership_id" : _1 }, new.first,
                 "only the duplicate column is dropped and the member number's heading renamed"
    assert_equal old.drop(1), new.drop(1)
    assert_equal %w[501 502 503 504 506 507 511 512], new.drop(1).map { _1[3] }
    assert_equal ["84.5", "10.0", "0.0", nil, "-12.5", "80.0", "20.0", "35.0"], new.drop(1).map { _1[6] }
  end

  def test_the_old_query_and_file_name
    old = File.read(File.join(OLD, "admin_reports_controller.rb"))
    assert_includes old, "Order.find(:all, :conditions => 'paid_on IS NOT NULL', :order => 'id asc')"
    assert_includes old, "'subscription_begins_on', 'subscription_begins_on', 'subscription_expires_on'"
    assert_match(/\Aattachment; filename="nzffa_allocations_\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d"\.csv\z/, old_report["disposition"])
    assert_equal "nzffa_allocations_2026-12-14.csv", report.filename(on: d("2026-12-14"))
  end

  # The old report crashed if any paid order had no subscription (its
  # nzffa_member_id calls reader on nil), so nothing downloaded. The port
  # is given the member number, and leaves the dates blank.
  def test_an_order_without_a_subscription
    no_sub = [207, nil, "2026-05-05", "Cash", nil, nil, nil, [[508, "levy", "No subscription", "5.00"]]]
    assert_match(/undefined method [`']reader' for nil \(NoMethodError\)/, old_report(ORDERS + [no_sub]).to_s)
    assert_equal [nil, nil, 207, 508, "levy", "No subscription", "5.0", "2026-05-05", "Cash", nil, nil],
                 report.rows([Order.new(id: 207, paid_on: d("2026-05-05"), payment_method: "Cash",
                                        lines: [Line.new(id: 508, kind: "levy", particular: "No subscription", amount: 5)])]).last
  end

  def test_the_begins_on_column_appears_once
    assert_equal 1, Allocations::COLUMNS.count("subscription_begins_on")
    row = report.rows(orders).find { _1[3] == 511 }
    assert_equal ["Online", "2026-04-01", "2027-03-31"], row.last(3)
  end
end
