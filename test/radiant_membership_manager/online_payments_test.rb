require "test_helper"

class OnlinePaymentsTest < Minitest::Test
  P = RadiantMembershipManager::OnlinePayments
  OLD = File.expand_path("../legacy/nzffa", __dir__)

  # A provider for the tests: remembers what it was asked and answers with
  # what it's given.
  class Recorder
    attr_reader :started
    def initialize(answer = nil) = @answer = answer
    def start(**args) = (@started = args; P::Start.new(url: "https://pay.example/1", id: "1"))
    def result(_params) = @answer
  end

  def teardown = P.reset!

  def test_the_chosen_provider_is_made_when_a_payment_needs_it
    made = 0
    P.register(:windcave, name: "Windcave") { made += 1; Recorder.new }
    P.register("other_pay", name: "Other") { raise "not chosen" }
    assert_equal({ "windcave" => "Windcave", "other_pay" => "Other" }, P.providers.transform_values(&:name))
    refute P.available?, "registered but not chosen: no online payments"

    choice = "windcave"
    P.choice = -> { choice }
    assert P.available?
    assert_equal "https://pay.example/1", P.start_order(7, amount: 10, return_url: "x").url
    assert_equal 2, made, "made afresh each time, so a changed setting counts at once"

    choice = "paypal"
    refute P.available?, "chosen but not installed: no online payments"
    choice = " "
    assert_instance_of P::None, P.gateway
  end

  def test_a_provider_needs_a_plain_key_and_a_maker
    assert_raises(ArgumentError) { P.register("Windcave", name: "Windcave") { 1 } }
    assert_raises(ArgumentError) { P.register(:windcave, name: "Windcave") }
  end

  def test_no_online_payments_without_a_provider
    refute P.available?
    assert_raises(P::NotAvailable) { P.start_order(7, amount: 10, return_url: "x") }
    assert_raises(P::NotAvailable) { P.order_result({}) }
  end

  def test_starting_an_order_payment
    P.gateway = recorder = Recorder.new
    assert P.available?, "a provider without available? is taken as available"
    start = P.start_order(7, amount: "45.5", return_url: "https://site/orders/payment_finished")
    assert_equal "https://pay.example/1", start.url
    assert_equal({ amount: BigDecimal("45.5"), reference: "Order:7", return_url: "https://site/orders/payment_finished",
                   notification_url: nil }, recorder.started)
    old = File.read(File.join(OLD, "orders_controller.rb"))
    assert_includes old, ':merchant_reference => "Order:#{@order.id}"'
  end

  def test_the_order_an_answer_is_about
    paid = P::Result.new(reference: "Order:7", paid: true, amount: BigDecimal("45.5"), message: "APPROVED")
    P.gateway = Recorder.new(paid)
    assert_equal [7, paid], P.order_result({})
    P.gateway = Recorder.new(paid.with(reference: "ConferenceSubscription:7"))
    assert_nil P.order_result({}), "only orders"
  end

  def test_an_order_is_paid_once
    paid = P::Result.new(reference: "Order:7", paid: true, amount: BigDecimal(1), message: "APPROVED")
    assert_equal :pay, P.outcome(paid, order_amount: "1.00", already_paid: false)
    assert_equal :already_paid, P.outcome(paid, order_amount: 1, already_paid: true), "a second answer for the same payment"
    assert_equal :not_paid, P.outcome(paid.with(paid: false), order_amount: 1, already_paid: false)
    assert_equal :not_paid, P.outcome(paid.with(paid: false), order_amount: 1, already_paid: true)
  end

  def test_the_amount_paid_must_match_the_order
    paid = P::Result.new(reference: "Order:7", paid: true, amount: BigDecimal("45.5"), message: "APPROVED")
    assert_equal :pay, P.outcome(paid, order_amount: BigDecimal("45.50"), already_paid: false)
    assert_equal :wrong_amount, P.outcome(paid, order_amount: "45.51", already_paid: false)
    assert_equal :wrong_amount, P.outcome(paid.with(amount: BigDecimal("4.55")), order_amount: "45.50", already_paid: false)
    assert_equal :already_paid, P.outcome(paid, order_amount: "99", already_paid: true), "nothing more to do once paid"
    old = File.read(File.join(OLD, "orders_controller.rb"))
    refute_match(/Amount/, old, "the old code never looked at the amount paid")
    old = File.read(File.join(OLD, "orders_controller.rb"))
    assert_match(/if result\['Success'\] == '1'\s+@order.paid!\('Online'\)/, old, "the old code paid on every answer")
  end
end
