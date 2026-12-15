require "date"

module RadiantMembershipManager
  # What paying for an order means, for the engine's Order model and its
  # online and admin order pages. Ported unchanged from NZFFA's Order model
  # and its OrdersController and Admin::OrdersController (bf0b6f3), apart
  # from the fixes noted. Pricing, upgrades and the Xero invoice are
  # ported elsewhere (PriceCalculator, Upgrade, Xero::InvoiceBuilder).
  module OrderPayment
    METHODS = Xero::PaymentMethods::METHODS
    NO_CHARGE = "NoCharge"
    ONLINE = "Online"

    # What happens when an order is paid: its paid date and method,
    # whether the subscription it replaces is cancelled, and the emails to
    # send (a donation receipt, and the office's notice of products to
    # send out).
    Paid = Data.define(:paid_on, :payment_method, :cancel_old_subscription, :donation_receipt, :products_notice)

    module_function

    # An order's paid date and method before it's saved, as before: one
    # that costs nothing and isn't paid is paid today, with no charge.
    def settle(amount:, paid_on:, payment_method:, today: Date.today)
      return [paid_on, payment_method] unless paid_on.nil? && amount.zero?

      [today, NO_CHARGE]
    end

    # The old validations on payment: a known method, and one whenever
    # the order is paid. [[attribute, message]].
    def errors(paid_on:, payment_method:)
      problems = []
      method = payment_method.to_s
      problems << [:payment_method, "is not included in the list"] unless method.strip.empty? || METHODS.include?(method)
      problems << [:payment_method, "can't be blank"] if paid_on && method.strip.empty?
      problems
    end

    # Whether an admin may delete an order: not one paid online.
    def deletable?(paid_on:, payment_method:) = !(paid_on && payment_method == ONLINE)

    # Order#paid!: the order is paid with a method on a day. The
    # subscription it replaces, if any, is cancelled. donation_receipt:
    # whether Donations#receipt? says one is due. products: whether the
    # order has product lines, which the office must send out.
    def pay(method, on: Date.today, replaces_subscription: false, donation_receipt: false, products: false)
      raise ArgumentError, "Payment method required" if method.to_s.strip.empty?

      Paid.new(paid_on: on, payment_method: method, cancel_old_subscription: replaces_subscription,
               donation_receipt:, products_notice: products)
    end

    # Order#check_if_paid: saving an order that has just become paid also
    # cancels the subscription it replaces.
    def just_paid?(paid_on_was:, paid_on:) = paid_on_was.nil? && !paid_on.nil?

    # The payment gateway's merchant reference for an order, and the order
    # id back from one. (The old code turned any "Class:id" it got back
    # into a class with Module.const_get; only orders are paid online.)
    def merchant_reference(order_id) = "Order:#{order_id}"

    def order_id(reference)
      kind, id = reference.to_s.split(":", 2)
      Integer(id, 10) if kind == "Order" && id&.match?(/\A\d+\z/)
    end

    # The back-office notice once an order is paid online, as before: a new
    # member's first paid order, or a renewal. paid_orders: how many of the
    # reader's orders are paid, this one included.
    def online_notice(paid_orders:) = paid_orders > 1 ? :member_renewed_online : :new_member_paid_registration

    # Admin::OrdersController#update: whether the admin has just marked an
    # unpaid order paid, by entering a paid date, so a donation receipt
    # may be due.
    def admin_marks_paid?(paid:, paid_on_param:) = !paid && paid_on_param.to_s.match?(/\d{4}-\d{1,2}-\d{2}/)

    # The payment details page is only for the order's own reader.
    def may_view_payment?(order_reader_id:, reader_id:) = order_reader_id == reader_id
  end
end
