require "radiant_membership_manager/reports"

module RadiantMembershipManager
  # The magazine deliveries report: a CSV of everyone to post the magazine
  # to, with their address and number of copies. Ported from NZFFA's
  # Admin::ReportsController#deliveries (bf0b6f3). The engine's admin
  # reports page offers it when the magazine is switched on.
  class MagazineDeliveries
    COLUMNS = %w[forename surname postal_address post_line1 post_line2 post_city post_province
                 post_country postcode num_copies].freeze

    attr_reader :organisation, :group_columns

    # group_columns: extra yes/no columns, each a heading and the reader
    # group whose members get "true" (NZFFA's indigenous_group_member
    # column, for group 209). From membership.reports.group_columns.
    def initialize(organisation:, group_columns: organisation.report_group_columns)
      @organisation, @group_columns = organisation, group_columns.freeze
    end

    # As before: an active subscription that includes the magazine.
    def self.due?(subscription, on:) = subscription.magazine && subscription.active?(on:)

    def headers = Reports.id_columns(organisation) + COLUMNS + group_columns.keys

    # The report's rows, headings first, for the subscriptions due on the
    # day, in the order given. As before, a subscription whose reader no
    # longer exists is left out, and a reader with two subscriptions due
    # appears twice.
    def rows(subscriptions, on:)
      due = subscriptions.select { |s| self.class.due?(s, on:) && s.subscriber }
      [headers, *due.map { |s| row(s) }]
    end

    def csv(subscriptions, on:) = Reports.csv(rows(subscriptions, on:))

    # The download's file name, such as
    # nzffa_tree_grower_magazine_deliveries_2026-12-13.csv. (The old one
    # closed its quotes before ".csv", so browsers could save it without
    # the extension.)
    def filename(on:)
      Reports.filename(organisation.short_name, organisation.magazine_settings&.fetch(:name) || "magazine", "deliveries", on:)
    end

    private

    def row(subscription)
      r = subscription.subscriber
      [*Reports.ids(r, organisation), r.forename, r.surname, r.postal_address, r.post_line1, r.post_line2, r.post_city,
       r.post_province, r.post_country, r.postcode, subscription.copies, *Reports.group_values(r, group_columns)]
    end
  end
end
