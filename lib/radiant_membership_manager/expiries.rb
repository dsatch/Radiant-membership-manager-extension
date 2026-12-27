require "radiant_membership_manager/reports"

module RadiantMembershipManager
  # The expiries report: a CSV of subscriptions that expired in the past
  # year whose readers haven't renewed, with their contact details, for
  # chasing renewals. Ported from NZFFA's
  # Admin::ReportsController#expiries (bf0b6f3).
  class Expiries
    COLUMNS = %w[expired_on forename surname postal_address post_line1 post_line2 post_city
                 post_province post_country postcode phone mobile].freeze

    attr_reader :organisation, :group_columns

    # group_columns: extra yes/no columns, as for MagazineDeliveries.
    def initialize(organisation:, group_columns: organisation.report_group_columns)
      @organisation, @group_columns = organisation, group_columns.freeze
    end

    # As before: expired before the day, and after the same day a year
    # earlier. Cancelled and unpaid subscriptions count too.
    def self.expired_in_the_past_year?(subscription, on:)
      subscription.expires_on < on && subscription.expires_on > on.prev_year
    end

    # The number of copies is a column only when the magazine is on. (The
    # old report always had it, filled with the subscription's copies
    # whether or not it included the magazine.)
    def headers = Reports.id_columns(organisation) + COLUMNS + (magazine? ? ["num_copies"] : []) + group_columns.keys

    # The report's rows, headings first, in the order given. As before, a
    # subscription is listed if it expired in the past year, its reader
    # still exists, and the reader has no active subscription on the day;
    # a reader with two such subscriptions appears twice. subscriptions
    # must include every subscription of the readers concerned, so their
    # active ones are seen.
    def rows(subscriptions, on:)
      active = subscriptions.select { |s| s.subscriber && s.active?(on:) }.map { |s| s.subscriber.id }.to_set
      due = subscriptions.select do |s|
        self.class.expired_in_the_past_year?(s, on:) && s.subscriber && !active.include?(s.subscriber.id)
      end
      [headers, *due.map { |s| row(s) }]
    end

    def csv(subscriptions, on:) = Reports.csv(rows(subscriptions, on:))

    # The download's file name, such as
    # nzffa_subscription_expiries_year_to_2026-12-13.csv. (The old one,
    # subscription_expiries_3_months_to_..., kept its name from when it
    # covered three months, and closed its quotes before ".csv".)
    def filename(on:) = Reports.filename(organisation.short_name, "subscription_expiries_year_to", on:)

    private

    def magazine? = organisation.magazine?

    def row(subscription)
      r = subscription.subscriber
      [*Reports.ids(r, organisation), subscription.expires_on.iso8601, r.forename, r.surname, r.postal_address, r.post_line1,
       r.post_line2, r.post_city, r.post_province, r.post_country, r.postcode, r.phone, r.mobile,
       *(magazine? ? [subscription.copies] : []), *Reports.group_values(r, group_columns)]
    end
  end
end
