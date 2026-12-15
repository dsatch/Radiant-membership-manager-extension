require "test_helper"
require "json"
require "open3"
require "rbconfig"

class AdminOrdersTest < Minitest::Test
  OLD = File.expand_path("../legacy/nzffa", __dir__)
  A = RadiantMembershipManager::AdminOrders

  # Runs NZFFA's Admin::OrdersController (a copy in test/legacy/nzffa) in
  # a separate Ruby with a stand-in Order, and prints what each action
  # did: the mails sent, whether groups were applied, and lines built.
  def old(cases)
    script = <<~'RUBY'
      require "json"
      require "date"
      module Admin; class ResourceController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
      end; end
      CALLS = []
      class BackOfficeMailer; def self.deliver_donation_receipt_to_member(*) = CALLS << "receipt"; end
      class AppliesSubscriptionGroups; def self.apply(*) = CALLS << "apply"; end
      class Order
        attr_accessor :paid_on, :receipt_due, :built
        def initialize(attrs = {}) = (@paid_on, @receipt_due, @built = attrs["paid_on"], attrs["receipt_due"], 0)
        def paid? = !paid_on.nil? && paid_on != ""
        def needs_donation_receipt? = receipt_due
        def update_attributes(attrs) = (@paid_on = attrs["paid_on"] unless attrs["paid_on"].nil?; true)
        def save = true
        def subscription = nil
        def reader = nil
        def order_lines = self
        def build = @built += 1
        def self.find(*) = $order
      end
      load File.join(ARGV[0], "admin_orders_controller.rb")
      class Admin::OrdersController
        attr_writer :params
        def params = @params
        def flash = {}
        def redirect_to(*) = nil
        def render(*) = nil
        def admin_order_path(*) = nil
      end
      out = JSON.parse(ARGV[1]).map do |c|
        CALLS.clear
        $order = Order.new("paid_on" => c["was_paid"] ? "2026-01-05" : nil, "receipt_due" => c["receipt_due"])
        ctl = Admin::OrdersController.new
        case c["action"]
        when "create"
          ctl.params = { order: { "paid_on" => c["paid_on"], "receipt_due" => c["receipt_due"] } }
          ctl.create
        when "update"
          ctl.params = { id: 1, order: { "paid_on" => c["paid_on"] } }
          ctl.update
        when "edit"
          ctl.params = { id: 1 }
          ctl.edit
          CALLS << "built #{$order.built}"
        end
        CALLS.dup
      end
      puts JSON.generate(out)
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, JSON.generate(cases))
    assert status.success?, err
    JSON.parse(out)
  end

  def actions(calls) = calls.map { { "receipt" => :donation_receipt, "apply" => :apply_groups }[_1] }

  def test_saving_matches_the_old_controller
    cases = [nil, "2026-12-16", "16/12/2026", ""].product([false, true], [false, true]).flat_map do |paid_on, was_paid, due|
      [{ "action" => "update", "paid_on" => paid_on, "was_paid" => was_paid, "receipt_due" => due }]
    end
    cases += [nil, "2026-12-16"].product([true]).map { |paid_on, due| { "action" => "create", "paid_on" => paid_on, "receipt_due" => due } }
    old(cases).zip(cases).each do |calls, c|
      # Whether the order is paid once saved: a blank paid date clears it.
      paid = c["action"] == "create" || !c["paid_on"].nil? ? !c["paid_on"].to_s.empty? : c["was_paid"]
      new = A.after_save(created: c["action"] == "create", paid:, was_paid: c["was_paid"], paid_on_param: c["paid_on"],
                         receipt_due: c["receipt_due"])
      assert_equal actions(calls), new, c.inspect
    end
  end

  def test_an_order_created_paid_only_gets_a_receipt_when_one_is_due
    calls = old([{ "action" => "create", "paid_on" => "2026-12-16", "receipt_due" => false }]).first
    assert_includes calls, "receipt", "the old controller sent one anyway"
    assert_equal [:apply_groups], A.after_save(created: true, paid: true, receipt_due: false), "as decided for donations"
  end

  def test_the_edit_form_adds_five_line_rows
    assert_equal ["built 5"], old([{ "action" => "edit" }]).first
    order = A::Order.new(id: 1, amount: 10, lines: [[3, "admin_levy", "Admin", BigDecimal("10")]])
    assert_equal 6, A.form_lines(order).size
    assert_equal [nil, nil, nil, nil], A.form_lines(order).last
    rows = [{ "id" => "3", "kind" => "admin_levy", "particular" => "Admin", "amount" => "10" },
            { "id" => "", "kind" => "", "particular" => " ", "amount" => "" },
            { "id" => "", "kind" => "extra", "particular" => "", "amount" => "5" }]
    assert_equal [rows[0], rows[2]], A.submitted_lines(rows)
    assert_includes File.read(File.join(OLD, "order.rb")), "accepts_nested_attributes_for :order_lines, reject_if: :all_blank"
  end

  def test_the_list
    a = A::Order.new(id: 1, subscription_id: 10, amount: 5, created_at: Time.new(2026, 1, 2))
    b = A::Order.new(id: 2, subscription_id: 11, amount: 5, created_at: Time.new(2026, 3, 4))
    c = A::Order.new(id: 3, subscription_id: 10, amount: 5, created_at: Time.new(2025, 1, 1))
    assert_equal [2, 1, 3], A.listing([a, b, c]).map(&:id), "newest first"
    assert_equal [1, 3], A.listing([a, b, c], subscription_ids: [10]).map(&:id), "a reader's"
    assert_includes File.read(File.join(OLD, "order.rb")), 'default_scope :order => "created_at DESC"'
    paid = A::Order.new(id: 4, subscription_id: 10, reader_name: "Ann Smith", amount: BigDecimal("1234.5"),
                        created_at: Time.new(2026, 12, 1, 9), paid_on: Date.new(2026, 12, 2), payment_method: "Online")
    assert_equal [4, 10, "Ann Smith", "$1,234.50", "2026-12-01", "2026-12-02", false], A.row(paid)
    assert_equal [1, 10, nil, "$5.00", "2026-01-02", "Not Paid", true], A.row(a)
    table = File.read(File.join(OLD, "admin_orders/_index_table.html.haml"))
    assert_includes table, "-if order.is_deletable?"
    assert_includes table, "Not Paid"
  end

  def test_the_order_page
    order = A::Order.new(id: 4, subscription_id: 10, reader_name: "Ann Smith", amount: BigDecimal("-12.5"), payment_method: "Cash",
                         lines: [[7, "forest_size_levy", "Refund", BigDecimal("-12.5")]])
    assert_equal({ "Reader" => "Ann Smith", "Subscription" => 10, "Amount" => "$-12.50", "Payment method" => "Cash",
                   "Subscription details" => "Begins: 2026-01-01", "Paid on" => "Not Paid" },
                 A.details(order, subscription_description: "Begins: 2026-01-01"))
    assert_equal [[7, "forest_size_levy", "Refund", "$-12.50"]], A.line_rows(order), "Rails 2.3 put the minus after the $"
    assert_nil A.money(nil)
    show = File.read(File.join(OLD, "admin_orders/show.html.haml"))
    %w[Reader: Amount: Payment\ method: Paid\ on:].each { assert_includes show, "%b #{_1}" }
  end
end
