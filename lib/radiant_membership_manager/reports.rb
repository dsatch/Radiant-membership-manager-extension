require "csv"
require "date"

module RadiantMembershipManager
  # What the admin reports (MagazineDeliveries, Expiries) share: the
  # subscriptions and subscribers they list, the old rule for an active
  # subscription, and the extra yes/no columns for reader groups.
  module Reports
    # What a report needs from a reader: id, member number, names, email,
    # postal address (as the reader extension formats it, one string) and
    # its parts, phone, mobile and fax numbers, group ids, and the members
    # report's special cases, bank account number and renewal email opt-out.
    # name: what the site calls them, for those without both names.
    Subscriber = Data.define(:id, :membership_id, :forename, :surname, :postal_address, :post_line1, :post_line2,
                             :post_city, :post_province, :post_country, :postcode, :phone, :mobile, :email, :group_ids,
                             :fax, :special_cases, :special_case_ids, :bank_account_number, :disallow_renewal_mails, :name) do
      def initialize(id:, membership_id: nil, forename: nil, surname: nil, postal_address: nil, post_line1: nil,
                     post_line2: nil, post_city: nil, post_province: nil, post_country: nil, postcode: nil,
                     phone: nil, mobile: nil, email: nil, group_ids: [], fax: nil, special_cases: nil, special_case_ids: [],
                     bank_account_number: nil, disallow_renewal_mails: nil, name: nil)
        super
      end
    end

    # A subscription: its id, dates, the paid date of its order, whether
    # it includes the magazine and how many copies, and its subscriber
    # (nil if the reader no longer exists).
    # group_ids: the subscription's groups, for the message options.
    Subscription = Data.define(:begins_on, :expires_on, :cancelled_on, :paid_on, :magazine, :copies, :subscriber, :id, :group_ids) do
      def initialize(begins_on:, expires_on:, paid_on: nil, magazine: false, copies: 1, cancelled_on: nil, subscriber: nil, id: nil,
                     group_ids: [])
        super
      end

      # The old Subscription.active_anytime scope: not cancelled, and its
      # order paid after 1 January 2001.
      def paid? = cancelled_on.nil? && !paid_on.nil? && paid_on > PAID_AFTER

      # The old Subscription.active scope: begun, not expired, not
      # cancelled, and its order paid after 1 January 2001.
      def active?(on:)
        begins_on <= on && expires_on >= on && cancelled_on.nil? && !paid_on.nil? && paid_on > PAID_AFTER
      end
    end

    PAID_AFTER = Date.new(2001, 1, 1)

    # A report's file name, such as
    # nzffa_tree_grower_magazine_deliveries_2026-12-13.csv.
    def self.filename(*parts, on:) = "#{parts.map { |p| slug(p) }.reject(&:empty?).join('_')}_#{on.iso8601}.csv"
    def self.slug(text) = text.to_s.downcase.gsub(/[^a-z0-9]+/, "_").gsub(/\A_+|_+\z/, "")

    # The extra yes/no columns: "true" or "false" for each group, as the
    # old reports printed them.
    def self.group_values(subscriber, group_columns) = group_columns.values.map { |id| subscriber.group_ids.include?(id).to_s }

    # The reader's id, and their member number where that's a number of its
    # own (membership.own_member_numbers?).
    def self.id_columns(organisation) = ["id", *(organisation.member_number_column if organisation.own_member_numbers?)]
    def self.ids(reader, organisation) = [reader.id, *([reader.membership_id] if organisation.own_member_numbers?)]

    def self.csv(rows) = CSV.generate { |out| rows.each { |r| out << r } }
  end
end
