require "test_helper"
require "json"
require "open3"
require "rbconfig"

class OrderPaymentTest < Minitest::Test
  OLD = File.expand_path("../legacy/nzffa", __dir__)
  P = RadiantMembershipManager::OrderPayment

  # Runs NZFFA's Order model and OrdersController (copies in
  # test/legacy/nzffa) in a separate Ruby, on orders given as JSON, and
  # prints what each step did.
  def old(cases)
    script = <<~'RUBY'
      require "json"
      require "date"
      require "bigdecimal"
      require "active_support"
      require "active_support/core_ext"
      module ActiveRecord; class Base
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        def self.delegate(*names, to:) = names.each { |n| define_method(n) { |*a| send(to).send(n, *a) } }
      end; end
      CALLS = []
      class BackOfficeMailer
        def self.method_missing(name, *) = CALLS << name.to_s
        def self.respond_to_missing?(*) = true
      end
      class AppliesSubscriptionGroups; def self.apply(*) = CALLS << "apply"; end
      class ReaderActionController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
      end
      load File.join(ARGV[0], "order.rb")
      load File.join(ARGV[0], "orders_controller.rb")
      Line = Struct.new(:kind, :particular, :amount)
      OldSub = Struct.new(:cancelled) { def cancel! = (self.cancelled = (cancelled || 0) + 1) }
      Sub = Struct.new(:contribute_to_research_fund, :donation, :research_fund_contribution_amount, :reader) do
        def research_fund_contribution_is_donation? = donation
      end
      class Order
        attr_accessor :id, :amount, :paid_on, :payment_method, :order_lines, :old_subscription, :subscription, :paid_on_was
        def paid_on_changed? = paid_on != paid_on_was
        def update_attribute(name, value) = (send("#{name}=", value); check_if_paid)
        def self.find(_) = $order
      end
      def order(c)
        Order.allocate.tap do |o|
          o.id = 7
          o.order_lines = c["lines"].map { |k, p, a| Line.new(k, p, BigDecimal(a)) }
          o.paid_on = c["paid_on"] && Date.parse(c["paid_on"])
          o.paid_on_was = o.paid_on
          o.payment_method = c["method"]
          o.old_subscription = OldSub.new if c["replaces"]
          o.subscription = Sub.new(true, c["donation"], c["donation"] ? 20 : 0, nil)
        end
      end
      cases = JSON.parse(ARGV[1])
      out = cases.map do |c|
        CALLS.clear
        o = $order = order(c)
        r = {}
        case c["step"]
        when "settle"
          o.before_validation
          r = { "amount" => BigDecimal(o.amount.to_s).to_s("F"), "paid_today" => o.paid_on&.to_date == Date.today, "method" => o.payment_method }
        when "deletable" then r = { "deletable" => o.is_deletable? }
        when "pay"
          begin
            o.paid!(c["pay_with"], Date.parse("2026-12-16"))
            r = { "paid_on" => o.paid_on.to_s, "method" => o.payment_method, "cancelled" => o.old_subscription&.cancelled.to_i.positive?,
                  "calls" => CALLS.dup }
          rescue => e
            r = { "error" => e.message }
          end
        when "online"
          paid = c["paid_orders"]
          o.subscription.reader = Struct.new(:orders).new(Array.new(paid) { Struct.new(:paid_on).new(Date.today) })
          result = { "MerchantReference" => c["reference"], "Success" => c["success"] }
          Object.const_set(:PxPayParty, Class.new) unless defined?(PxPayParty)
          PxPayParty.define_singleton_method(:payment_response) { |_| result }
          ctl = OrdersController.new
          ctl.define_singleton_method(:params) { { result: "x" } }
          ctl.define_singleton_method(:render) { |v| CALLS << "render #{v}" }
          ctl.payment_finished
          r = { "method" => o.payment_method, "calls" => CALLS.dup }
        end
        r
      end
      puts JSON.generate(out)
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, JSON.generate(cases))
    assert status.success?, err
    JSON.parse(out)
  end

  LINES = { "free" => [["admin_levy", "Admin", "10"], ["admin_levy", "Admin", "-10"]],
            "credit" => [["admin_levy", "Admin", "10"], ["forest_size_levy", "Old", "-30"]],
            "charge" => [["admin_levy", "Admin", "10"], ["extra_product", "2x Book (3)", "40"]] }.freeze

  def total(lines) = [lines.sum { |*, a| BigDecimal(a) }, BigDecimal("0")].max

  def test_settling_an_order_matches_the_old_model
    cases = LINES.keys.product([nil, "2026-01-05"], [nil, "Cash"]).map do |key, paid, method|
      { "step" => "settle", "lines" => LINES[key], "paid_on" => paid, "method" => method }
    end
    old(cases).zip(cases).each do |o, c|
      amount = total(c["lines"])
      paid_on, method = P.settle(amount:, paid_on: c["paid_on"] && Date.parse(c["paid_on"]), payment_method: c["method"])
      assert_equal o["amount"], amount.to_s("F"), c.inspect
      o["method"].nil? ? assert_nil(method, c.inspect) : assert_equal(o["method"], method, c.inspect)
      assert_equal o["paid_today"], paid_on == Date.today, c.inspect
    end
  end

  def test_deleting_matches_the_old_model
    cases = [[nil, nil], ["2026-01-05", "Online"], ["2026-01-05", "Cash"], [nil, "Online"]].map do |paid, method|
      { "step" => "deletable", "lines" => [], "paid_on" => paid, "method" => method }
    end
    old(cases).zip(cases).each do |o, c|
      assert_equal o["deletable"], P.deletable?(paid_on: c["paid_on"], payment_method: c["method"]), c.inspect
    end
  end

  def test_paying_matches_the_old_model
    cases = [[false, false, "charge", "Cash"], [true, false, "credit", "Online"], [false, true, "free", "Cheque"],
             [true, true, "charge", "Direct Debit"], [false, false, "credit", ""], [false, false, "credit", nil]].map do |replaces, donation, key, method|
      { "step" => "pay", "lines" => LINES[key], "replaces" => replaces, "donation" => donation, "pay_with" => method }
    end
    old(cases).zip(cases).each do |o, c|
      products = c["lines"].any? { |kind, *| kind == "extra_product" }
      if o["error"]
        assert_equal "Payment method required", o["error"]
        assert_raises(ArgumentError) { P.pay(c["pay_with"]) }
        next
      end
      paid = P.pay(c["pay_with"], on: Date.new(2026, 12, 16), replaces_subscription: c["replaces"], donation_receipt: c["donation"], products:)
      assert_equal [o["paid_on"], o["method"], o["cancelled"]], [paid.paid_on.to_s, paid.payment_method, paid.cancel_old_subscription], c.inspect
      assert_equal o["calls"].include?("deliver_donation_receipt_to_member"), paid.donation_receipt, c.inspect
      assert_equal o["calls"].include?("deliver_order_with_extra_products_paid"), paid.products_notice, c.inspect
    end
  end

  def test_online_payments_match_the_old_controller
    cases = [["Order:7", "1", 1], ["Order:7", "1", 3], ["Order:7", "0", 1]].map do |ref, success, paid|
      { "step" => "online", "lines" => LINES["charge"], "reference" => ref, "success" => success, "paid_orders" => paid }
    end
    old(cases).zip(cases).each do |o, c|
      assert_equal 7, P.order_id(c["reference"])
      if c["success"] == "1"
        assert_equal "Online", o["method"]
        assert_includes o["calls"], "apply", "the subscription's groups are applied"
        assert_includes o["calls"], "deliver_#{P.online_notice(paid_orders: c['paid_orders'])}", c.inspect
      else
        assert_equal ["render failure"], o["calls"]
      end
    end
    assert_equal "Order:7", P.merchant_reference(7)
    assert_nil P.order_id("Reader:7"), "only orders, where the old code would find any class"
    assert_nil P.order_id("Order:7x")
    assert_includes File.read(File.join(OLD, "orders_controller.rb")), "@order = Module.const_get(model_class).find(id)"
  end

  def test_admin_rules
    admin = File.read(File.join(OLD, "admin_orders_controller.rb"))
    assert_includes admin, %q(if !@order.paid? && params[:order]["paid_on"] =~ /[\d]{4}-[\d]{1,2}-[\d]{2}/)
    assert P.admin_marks_paid?(paid: false, paid_on_param: "2026-12-16")
    assert P.admin_marks_paid?(paid: false, paid_on_param: "x2026-1-16x"), "unanchored, as before"
    refute P.admin_marks_paid?(paid: true, paid_on_param: "2026-12-16")
    refute P.admin_marks_paid?(paid: false, paid_on_param: "")
    controller = File.read(File.join(OLD, "orders_controller.rb"))
    assert_includes controller, "if @reader != current_reader"
    assert P.may_view_payment?(order_reader_id: 4, reader_id: 4)
    refute P.may_view_payment?(order_reader_id: 4, reader_id: 5)
  end

  def test_validations_and_check_if_paid
    model = File.read(File.join(OLD, "order.rb"))
    assert_includes model, "validates_inclusion_of :payment_method, in: PAYMENT_METHODS, allow_blank: true"
    assert_includes model, "validates_presence_of :payment_method, if: :paid_on"
    assert_includes model, "PAYMENT_METHODS = ['Direct Debit', 'Direct Credit', 'Credit Card', 'Cheque', 'Cash', 'Online', 'NoCharge']"
    assert_equal ["Direct Debit", "Direct Credit", "Credit Card", "Cheque", "Cash", "Online", "NoCharge"], P::METHODS
    assert_empty P.errors(paid_on: nil, payment_method: nil)
    assert_empty P.errors(paid_on: Date.today, payment_method: "Cash")
    assert_equal [[:payment_method, "can't be blank"]], P.errors(paid_on: Date.today, payment_method: "")
    assert_equal [[:payment_method, "is not included in the list"]], P.errors(paid_on: nil, payment_method: "Bitcoin")
    assert P.just_paid?(paid_on_was: nil, paid_on: Date.today)
    refute P.just_paid?(paid_on_was: Date.today, paid_on: Date.today + 1)
    refute P.just_paid?(paid_on_was: nil, paid_on: nil)
  end
end
