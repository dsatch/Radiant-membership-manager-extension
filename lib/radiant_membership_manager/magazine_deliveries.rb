require "csv"
require "date"

module RadiantMembershipManager
  # The magazine deliveries report: a CSV of everyone to post the magazine
  # to, with their address and number of copies. Ported from NZFFA's
  # Admin::ReportsController#deliveries (bf0b6f3). The engine's admin
  # reports page offers it when the magazine is switched on.
  class MagazineDeliveries
    # What the report needs from a subscriber: the reader's id, member
    # number, names, postal address (as the reader extension formats it,
    # one string) and its parts, and the reader's group ids.
    Subscriber = Data.define(:id, :membership_id, :forename, :surname, :postal_address, :post_line1, :post_line2,
                             :post_city, :post_province, :post_country, :postcode, :group_ids) do
      def initialize(id:, membership_id: nil, forename: nil, surname: nil, postal_address: nil, post_line1: nil,
                     post_line2: nil, post_city: nil, post_province: nil, post_country: nil, postcode: nil, group_ids: [])
        super
      end
    end

    # A subscription: its dates, the paid date of its order, whether it
    # includes the magazine and how many copies, and its subscriber (nil
    # if the reader no longer exists).
    Subscription = Data.define(:begins_on, :expires_on, :cancelled_on, :paid_on, :magazine, :copies, :subscriber) do
      def initialize(begins_on:, expires_on:, paid_on:, magazine:, copies: 1, cancelled_on: nil, subscriber: nil)
        super
      end
    end

    # The old check for a paid order: paid after 1 January 2001, as the
    # Subscription.active scope had it.
    PAID_AFTER = Date.new(2001, 1, 1)

    COLUMNS = %w[id membership_id forename surname postal_address post_line1 post_line2 post_city post_province
                 post_country postcode num_copies].freeze

    attr_reader :organisation, :group_columns

    # group_columns: extra yes/no columns, each a heading and the reader
    # group whose members get "true" (NZFFA's indigenous_group_member
    # column, for group 209). From membership.magazine.deliveries_group_columns.
    def initialize(organisation:, group_columns: organisation.deliveries_group_columns)
      @organisation, @group_columns = organisation, group_columns.freeze
    end

    # As before: an active subscription (begun, not expired, not
    # cancelled, its order paid) that includes the magazine.
    def self.due?(subscription, on:)
      s = subscription
      s.magazine && s.begins_on <= on && s.expires_on >= on && s.cancelled_on.nil? && !s.paid_on.nil? && s.paid_on > PAID_AFTER
    end

    def headers = COLUMNS + group_columns.keys

    # The report's rows, headings first, for the subscriptions due on the
    # day, in the order given. As before, a subscription whose reader no
    # longer exists is left out, and a reader with two subscriptions due
    # appears twice.
    def rows(subscriptions, on:)
      due = subscriptions.select { |s| self.class.due?(s, on:) && s.subscriber }
      [headers, *due.map { |s| row(s) }]
    end

    def csv(subscriptions, on:) = CSV.generate { |out| rows(subscriptions, on:).each { |r| out << r } }

    # The download's file name, such as
    # nzffa_tree_grower_magazine_deliveries_2026-12-13.csv. (The old one
    # closed its quotes before ".csv", so browsers could save it without
    # the extension.)
    def filename(on:) = "#{slug(organisation.short_name)}_#{slug(organisation.magazine_settings&.fetch(:name) || 'magazine')}_deliveries_#{on.iso8601}.csv"

    private

    def row(subscription)
      r = subscription.subscriber
      [r.id, r.membership_id, r.forename, r.surname, r.postal_address, r.post_line1, r.post_line2, r.post_city,
       r.post_province, r.post_country, r.postcode, subscription.copies,
       *group_columns.values.map { |group_id| r.group_ids.include?(group_id).to_s }]
    end

    def slug(text) = text.to_s.downcase.gsub(/[^a-z0-9]+/, "_").gsub(/\A_+|_+\z/, "")
  end
end
