module RadiantMembershipManager
  # How much of a year a term counts as, for pricing and for credit when a
  # member upgrades part-way through.
  module Proration
    # Counts in fixed steps on given days of the year. With the default
    # quarter days (15 February, May, August and November), joining in June
    # costs half a year. These are the dates NZFFA and Specialty Timbers have
    # always used; they come from the Tree Grower magazine's issue dates.
    class Quarterly
      DEFAULT_DAYS = [[2, 15], [5, 15], [8, 15], [11, 15]].freeze

      attr_reader :days

      def initialize(days: DEFAULT_DAYS)
        raise ArgumentError, "give at least one [month, day]" if days.empty?
        @days = days.map { |month, day| [Integer(month), Integer(day)] }.sort.freeze
        @step = Rational(1, @days.size)
      end

      # Each quarter day after the first date, up to and including the
      # second, counts one step.
      def years(from, to)
        from = from.to_date
        to = to.to_date
        return Rational(0) if to <= from
        steps = (from.year..to.year).sum do |year|
          @days.count do |month, day|
            date = Date.new(year, month, day)
            date > from && date <= to
          end
        end
        steps * @step
      end
    end

    # Counts days, both ends included, as a fraction of 365.
    class Daily
      def years(from, to)
        from = from.to_date
        to = to.to_date
        return Rational(0) if to < from
        Rational((to - from).to_i + 1, 365)
      end
    end

    # The share of a term already used on a date: 0 before it begins, 1
    # after it ends, and 1 for a term too short to count.
    def self.fraction_used(term, on:, policy:)
      on = on.to_date
      return Rational(0) if on < term.begins_on
      return Rational(1) if on > term.expires_on
      full = policy.years(term.begins_on, term.expires_on)
      return Rational(1) if full.zero?
      1 - (policy.years(on, term.expires_on) / full)
    end
  end
end
