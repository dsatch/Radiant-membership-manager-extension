module RadiantMembershipManager
  # The dates a subscription runs, inclusive.
  Term = Data.define(:begins_on, :expires_on) do
    def initialize(begins_on:, expires_on:)
      begins_on = begins_on.to_date
      expires_on = expires_on.to_date
      raise ArgumentError, "a term can't expire before it begins" if expires_on < begins_on
      super
    end

    # The usual term: from a date to the end of that calendar year.
    def self.rest_of_year(from)
      from = from.to_date
      new(begins_on: from, expires_on: Date.new(from.year, 12, 31))
    end

    def self.year(year)
      new(begins_on: Date.new(year, 1, 1), expires_on: Date.new(year, 12, 31))
    end

    def cover?(date)
      (begins_on..expires_on).cover?(date.to_date)
    end
  end
end
