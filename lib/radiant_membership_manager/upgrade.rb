module RadiantMembershipManager
  # Prices a change to a paid subscription part-way through its term: the
  # new subscription in full, less a credit for the unused part of each
  # refundable line on the current order.
  class Upgrade
    attr_reader :calculator

    def initialize(calculator:)
      @calculator = calculator
    end

    # current_lines: the lines of the paid order being replaced.
    # current_term: that order's term. on: the day of the upgrade.
    # The rest are as for PriceCalculator#quote.
    def quote(current_lines:, current_term:, on:, **new_subscription)
      draft = calculator.quote(**new_subscription)
      unused = 1 - Proration.fraction_used(current_term, on:, policy: calculator.proration)
      current_lines.each do |line|
        next unless line.refundable && !line.amount.zero?
        refund = line.refund(unused)
        draft.add(refund) unless refund.amount.zero?
      end
      draft.remove_cancelling_lines!
    end
  end
end
