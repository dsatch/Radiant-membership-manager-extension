require "bigdecimal"
require "radiant_membership_manager/reports"

module RadiantMembershipManager
  # The allocations report: a CSV of every line of every paid order, for
  # seeing where each payment went (levels, levies, the magazine,
  # donations). Ported from NZFFA's Admin::ReportsController#allocations
  # (bf0b6f3), with OrderLine's delegations to its order.
  class Allocations
    # What the report needs from a saved order line: its id, kind,
    # particular (its description) and amount, as stored.
    Line = Data.define(:id, :kind, :particular, :amount) do
      def initialize(id:, kind: nil, particular: nil, amount: nil) = super
    end

    # What it needs from a paid order: its id, subscription id, paid date,
    # payment method, the member number of the subscription's reader, the
    # subscription's dates (nil if it has none), and its lines.
    Order = Data.define(:id, :subscription_id, :paid_on, :payment_method, :membership_id,
                        :subscription_begins_on, :subscription_expires_on, :lines) do
      def initialize(id:, paid_on: nil, subscription_id: nil, payment_method: nil, membership_id: nil,
                     subscription_begins_on: nil, subscription_expires_on: nil, lines: [])
        super
      end
    end

    # The old report's columns, less its second subscription_begins_on
    # (a duplicate of the first).
    COLUMNS = %w[subscription_id order_id order_line_id kind particular amount
                 paid_on payment_method subscription_begins_on subscription_expires_on].freeze

    attr_reader :organisation

    def initialize(organisation:)
      @organisation = organisation
    end

    # As before: every line of every order with a paid date, whatever its
    # amount, orders by id and each order's lines by id.
    def rows(orders)
      paid = orders.reject { |o| o.paid_on.nil? }.sort_by(&:id)
      [[organisation.member_number_column, *COLUMNS], *paid.flat_map { |o| o.lines.sort_by(&:id).map { |l| row(o, l) } }]
    end

    def csv(orders) = Reports.csv(rows(orders))

    # The download's file name, such as nzffa_allocations_2026-12-14.csv.
    # (The old one had the time too, with colons, and closed its quotes
    # before ".csv".)
    def filename(on:) = Reports.filename(organisation.short_name, "allocations", on:)

    private

    def row(order, line)
      [order.membership_id, order.subscription_id, order.id, line.id, line.kind, line.particular,
       line.amount && BigDecimal(line.amount.to_s).to_s("F"), order.paid_on.iso8601, order.payment_method,
       order.subscription_begins_on&.iso8601, order.subscription_expires_on&.iso8601]
    end
  end
end
