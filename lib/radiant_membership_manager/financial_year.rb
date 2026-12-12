module RadiantMembershipManager
  # The organisation's financial year, which decides whether a payment is in
  # advance (for a subscription that runs into next year) and when its
  # invoice is dated. NZFFA and Specialty Timbers end theirs on 31 December.
  FinancialYear = Data.define(:end_month, :end_day) do
    def initialize(end_month: 12, end_day: 31)
      Date.new(2001, end_month, end_day) # raises for an impossible date
      super
    end

    # The last day of the financial year that date falls in.
    def end_on(date)
      date = date.to_date
      year_end = Date.new(date.year, end_month, end_day)
      date > year_end ? Date.new(date.year + 1, end_month, end_day) : year_end
    end

    def advance?(term, today:)
      term.expires_on > end_on(today)
    end

    # Advance payments are invoiced on the first day of the next financial
    # year, so they count towards that year's income.
    def invoice_date(term, today:)
      advance?(term, today:) ? end_on(today) + 1 : today.to_date
    end
  end
end
