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

  def teardown = P.gateway = nil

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
    assert P.settle?(paid, already_paid: false)
    refute P.settle?(paid, already_paid: true), "a second answer for the same payment"
    refute P.settle?(paid.with(paid: false), already_paid: false)
    old = File.read(File.join(OLD, "orders_controller.rb"))
    assert_match(/if result\['Success'\] == '1'\s+@order.paid!\('Online'\)/, old, "the old code paid on every answer")
  end
end
