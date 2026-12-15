require "date"
require "active_support"
require "active_support/number_helper"

module RadiantMembershipManager
  # What the admin order pages show and do, for the engine to draw: the
  # order list, the order page, the edit form's line rows, and what
  # saving an order sets off. Ported unchanged from NZFFA's
  # Admin::OrdersController and its views (bf0b6f3, the same on Specialty
  # Timbers' production branch).
  module AdminOrders
    # An order as the pages see it. lines: [[id, kind, particular, amount]].
    Order = Data.define(:id, :subscription_id, :reader_name, :amount, :created_at, :paid_on, :payment_method, :lines) do
      def initialize(id:, amount:, subscription_id: nil, reader_name: nil, created_at: nil, paid_on: nil, payment_method: nil,
                     lines: [])
        super
      end
    end

    # The edit form adds this many empty line rows, as before.
    BLANK_LINES = 5

    module_function

    # The list: every order, or a reader's (the orders of any of their
    # subscriptions), newest first, as the old default scope had it.
    def listing(orders, subscription_ids: nil)
      orders = orders.select { |o| subscription_ids.include?(o.subscription_id) } if subscription_ids
      orders.sort_by { |o| o.created_at || Time.at(0) }.reverse
    end

    # A row of the list: id, subscription id, reader's name, amount,
    # created date, paid date or "Not Paid", and whether it may be deleted
    # (the old list showed "Not deletable" instead of the remove link).
    def row(order)
      [order.id, order.subscription_id, order.reader_name, money(order.amount), order.created_at&.to_date&.iso8601,
       order.paid_on ? order.paid_on.iso8601 : "Not Paid",
       OrderPayment.deletable?(paid_on: order.paid_on, payment_method: order.payment_method)]
    end

    # The order page's details, label => value, then its lines as id, kind,
    # particular and amount.
    def details(order, subscription_description: nil)
      { "Reader" => order.reader_name, "Subscription" => order.subscription_id, "Amount" => money(order.amount),
        "Payment method" => order.payment_method, "Subscription details" => subscription_description,
        "Paid on" => order.paid_on ? order.paid_on.iso8601 : "Not Paid" }
    end

    def line_rows(order) = order.lines.map { |id, kind, particular, amount| [id, kind, particular, money(amount)] }

    # The edit form's line rows: the order's lines, then BLANK_LINES empty
    # ones to add lines with.
    def form_lines(order) = order.lines + Array.new(BLANK_LINES) { [nil, nil, nil, nil] }

    # The line rows saved from the form, as before: a row whose fields are
    # all blank is left out (accepts_nested_attributes_for's all_blank).
    # rows: hashes of "id", "kind", "particular" and "amount".
    def submitted_lines(rows) = rows.reject { |row| row.values.all? { |v| v.to_s.strip.empty? } }

    # What saving an order sets off, as before. An order created already
    # paid, or one an admin has just marked paid by entering a paid date,
    # may need a donation receipt (Donations#receipt? says whether one is
    # due, as decided); and a paid order's subscription groups are
    # applied, after updating as well as creating.
    def after_save(created:, paid:, was_paid: false, paid_on_param: nil, receipt_due: false)
      actions = []
      receipt_moment = created ? paid : OrderPayment.admin_marks_paid?(paid: was_paid, paid_on_param:)
      actions << :donation_receipt if receipt_moment && receipt_due
      actions << :apply_groups if paid
      actions
    end

    # Amounts as Rails 2.3's number_to_currency showed them: $1,234.50, and
    # $-12.50 for a refund.
    def money(amount)
      return if amount.nil?

      ActiveSupport::NumberHelper.number_to_currency(amount, negative_format: "%u-%n")
    end
  end
end
