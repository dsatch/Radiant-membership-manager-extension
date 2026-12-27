require "bigdecimal"
require "radiant_membership_manager/reports"

module RadiantMembershipManager
  # The payments report: a CSV of every paid order, for reconciling with
  # the bank and Xero. Ported from NZFFA's Admin::ReportsController#payments
  # (bf0b6f3).
  class Payments
    # What the report needs from an order: its id, its subscription's id,
    # amount, paid date and payment method, and the member number of the
    # subscription's reader (nil if there's no reader).
    Order = Data.define(:id, :subscription_id, :amount, :paid_on, :payment_method, :membership_id) do
      def initialize(id:, amount:, paid_on: nil, subscription_id: nil, payment_method: nil, membership_id: nil)
        super
      end
    end

    COLUMNS = %w[subscription_id order_id amount paid_on payment_method].freeze

    attr_reader :organisation

    def initialize(organisation:)
      @organisation = organisation
    end

    # As before: every order with a paid date, whatever its amount
    # (refunds and no-charge orders included), by order id.
    def rows(orders)
      paid = orders.reject { |o| o.paid_on.nil? }.sort_by(&:id)
      [[organisation.member_number_column, *COLUMNS], *paid.map { |o| row(o) }]
    end

    def csv(orders) = Reports.csv(rows(orders))

    # The download's file name, such as nzffa_payments_2026-12-14.csv.
    # (The old one had the time too, with colons, such as
    # nzffa_payments_2026-12-14T15:20:31+13:00, and closed its quotes
    # before ".csv".)
    def filename(on:) = Reports.filename(organisation.short_name, "payments", on:)

    private

    # The amount as the old report printed it: BigDecimal in plain
    # notation, as Rails formats it, such as 50.0 or -12.5.
    def row(order)
      [order.membership_id, order.subscription_id, order.id, BigDecimal(order.amount.to_s).to_s("F"),
       order.paid_on.iso8601, order.payment_method]
    end
  end
end
