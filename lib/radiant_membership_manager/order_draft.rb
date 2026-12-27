module RadiantMembershipManager
  # The lines of an order before it is saved: what a member is quoted and
  # what goes on the invoice in the accounts.
  class OrderDraft
    attr_reader :lines

    def initialize(lines = [])
      @lines = lines.dup
    end

    def add(line)
      @lines << line
      self
    end

    # What the member pays. Never below zero: credit beyond the new price is
    # not paid out.
    def total
      [@lines.sum(BigDecimal("0"), &:amount), BigDecimal("0")].max
    end

    def no_charge?
      total.zero?
    end

    def refunds
      @lines.select(&:refund?)
    end

    def credit
      -refunds.sum(BigDecimal("0"), &:amount)
    end

    # Drops each charge that a refund exactly cancels, with that refund, so
    # an upgrade that keeps the same level shows only what changed.
    def remove_cancelling_lines!
      @lines.select(&:refund?).each do |refund|
        next unless @lines.include?(refund)
        charge = @lines.find { |line| !line.refund? && line.cancels?(refund) }
        next unless charge
        @lines.delete_at(@lines.index(charge))
        @lines.delete_at(@lines.index(refund))
      end
      self
    end
  end
end
