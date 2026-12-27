require "test_helper"
require "json"
require "open3"
require "rbconfig"

class PaymentsTest < Minitest::Test
  include MembershipFixtures

  OLD = File.expand_path("../legacy/nzffa", __dir__)
  Order = Payments::Order

  ORG = { "membership.own_member_numbers?" => "true", "membership.member_id_label" => "Membership ID",
          "membership.name" => "New Zealand Farm Forestry Association Inc.", "membership.short_name" => "NZFFA",
          "membership.website" => "https://www.nzffa.org.nz", "membership.sender_email" => "noreply@nzffa.org.nz", "membership.secretary_group_id" => "219" }.freeze

  # Orders: id, subscription id, amount, paid on (nil: unpaid), payment
  # method, member number (nil: the subscription has no reader).
  ORDERS = [
    [105, 55, "61.00", "2026-03-02", "Online", "1001"],
    [101, 51, "119.50", "2026-01-15", "Direct Credit", "1002"],
    [102, 52, "49.50", nil, nil, "1003"],                  # unpaid
    [103, 53, "-12.50", "2026-02-01", "Direct Credit", "1004"], # a refund
    [104, 54, "0.00", "2026-02-20", "NoCharge", "1005"],
    [106, 56, "80.00", "2026-01-02", "Cheque", nil],       # reader deleted, paid before earlier orders
    [107, 57, "1234567.89", "2026-05-05", "Cash", "1007"]
  ].freeze

  # Runs the old action with NZFFA's own Order (test/legacy/nzffa/order.rb)
  # on stubbed ActiveRecord: its query, paid orders by id, is emulated from
  # its conditions (pinned below). Rails 2.3 and today's Active Support
  # both print a BigDecimal in plain notation.
  def old_report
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
      Reader = Struct.new(:nzffa_membership_id)
      Sub = Struct.new(:reader)
      class Order
        attr_accessor :id, :subscription_id, :amount, :paid_on, :payment_method, :subscription
        def reader = subscription.reader # delegate :reader, to: :subscription
        def self.find(_, conditions:, order:)
          raise "unexpected query" unless conditions == "paid_on IS NOT NULL" && order == "id asc"
          ORDERS.reject { |o| o.paid_on.nil? }.sort_by(&:id)
        end
      end
      ORDERS = JSON.parse(ARGV[1]).map do |id, sub, amount, paid, method, num|
        Order.allocate.tap do |o|
          o.id, o.subscription_id, o.amount, o.payment_method = id, sub, BigDecimal(amount), method
          o.paid_on = paid && Date.parse(paid)
          o.subscription = Sub.new(num && Reader.new(num))
        end
      end
      load File.join(ARGV[0], "admin_reports_controller.rb")
      c = Admin::ReportsController.new
      c.payments
      puts JSON.generate("csv" => c.text, "disposition" => c.headers["Content-Disposition"])
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, JSON.generate(ORDERS))
    assert status.success?, err
    JSON.parse(out)
  end

  def orders
    ORDERS.map do |id, sub, amount, paid, method, num|
      Order.new(id:, subscription_id: sub, amount: BigDecimal(amount), paid_on: paid && d(paid), payment_method: method, membership_id: num)
    end
  end

  def report = Payments.new(organisation: Organisation.from_settings(ORG))

  def test_the_same_report_as_nzffas
    old = CSV.parse(old_report["csv"])
    new = CSV.parse(report.csv(orders))
    assert_equal old.first.map { _1 == "nzffa_member_id" ? "membership_id" : _1 }, new.first, "only the member number's heading is renamed"
    assert_equal old.drop(1), new.drop(1)
    assert_equal %w[101 103 104 105 106 107], new.drop(1).map { _1[2] }
    assert_equal %w[119.5 -12.5 0.0 61.0 80.0 1234567.89], new.drop(1).map { _1[3] }
  end

  def test_the_old_query_and_file_name
    old = File.read(File.join(OLD, "admin_reports_controller.rb"))
    assert_includes old, "Order.find(:all, :conditions => 'paid_on IS NOT NULL', :order => 'id asc')"
    assert_match(/\Aattachment; filename="nzffa_payments_\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d"\.csv\z/, old_report["disposition"])
    assert_equal "nzffa_payments_2026-12-14.csv", report.filename(on: d("2026-12-14"))
  end

  def test_an_order_without_a_reader_has_no_member_number
    assert_equal [nil, 9, 1, "5.0", "2026-01-01", "Cash"],
                 report.rows([Order.new(id: 1, subscription_id: 9, amount: 5, paid_on: d("2026-01-01"), payment_method: "Cash")]).last
  end
end
