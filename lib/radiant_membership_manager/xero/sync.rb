require "xero-ruby"

module RadiantMembershipManager
  module Xero
    # What the Xero admin pages and the weekly payment sync do, for the
    # engine to carry out: the connection's status page, sending orders to
    # Xero as invoices, marking orders paid from payments recorded in Xero,
    # and finding or making a reader's Xero contact. Ported from NZFFA's
    # Admin::XeroController, Admin::Xero::OrdersController and
    # PaymentsController, XeroSync, XeroOrderSync, XeroConnection,
    # Order#create_xero_invoice and #update_xero_invoice, and
    # ReaderMixin#get_contact_id (the same on Specialty Timbers' production
    # branch). Talking to Xero, saving records and the cron job
    # (synchronize_xero_payments, Sundays at 7:02) are left to the engine.
    #
    # Changes, as decided on 17 December 2026:
    #
    # - The payment sync marks only unpaid orders paid. The old one paid an
    #   order again whenever Xero showed its invoice paid, so an order paid
    #   online, whose payment the office then recorded in Xero, sent its
    #   donation receipt and products email again and had its payment
    #   method changed from Online.
    # - Sending an order to Xero clears its needs-update flag. Nothing
    #   cleared it before, so a flagged order was sent again, and reported
    #   as failed, on every sync.
    # - A reader's existing Xero contact is used only if its name and email
    #   both match; otherwise a new one is made. The old code took the
    #   first contact with the same name, so two members with one name
    #   shared a contact, and a name with a double quote broke the search.
    #   The search now goes by search term, not a query built from the name.
    # - The connection's tokens are kept in the database, encrypted, where
    #   the old code wrote them into config/application.yml; Xero gives a
    #   new refresh token each time the connection renews. The Xero app's
    #   client id and secret are in Rails' encrypted credentials.
    # - The orders sent to Xero start from the membership.xero.invoices_since
    #   setting, blank for all, where the old code had 2020 written in.
    module Sync
      # What the site asks Xero for: invoices and payments, contacts, and
      # renewing the connection without the office signing in again.
      SCOPES = "accounting.transactions accounting.contacts offline_access"
      NO_CONNECTION = "There is no longer an active connection to the Xero API."
      # A pause between payments, to stay under Xero's limit of 60 calls a
      # minute: each payment takes two calls.
      PAUSE_SECONDS = 2
      # The payment sync's first run looks back a week.
      FIRST_LOOK_BACK = 7 * 24 * 60 * 60

      # The connection is active while its access token hasn't expired.
      # expires_at: seconds since 1970, nil without a token.
      def self.active?(expires_at, now: Time.now) = !expires_at.nil? && expires_at.to_i > now.to_i

      # The status page: whether the connection is active once the engine
      # has tried renewing it from the refresh token, and if not, the
      # message and the address to sign in to Xero again.
      Status = Data.define(:active, :error, :auth_url)

      def self.status(active:, auth_url:)
        active ? Status.new(active: true, error: nil, auth_url: nil) : Status.new(active: false, error: NO_CONNECTION, auth_url:)
      end

      # An order, as the sync needs it. amount: nil, or the order's amount.
      Order = Data.define(:id, :xero_id, :needs_xero_update, :amount, :created_at, :paid_on) do
        def initialize(id:, xero_id: nil, needs_xero_update: false, amount: nil, created_at: nil, paid_on: nil) = super
        def synced? = !xero_id.nil? && needs_xero_update != true
        def paid? = !paid_on.nil?
      end

      # The orders still to send to Xero: never sent, or flagged as
      # needing an update; with an amount other than zero; and created on
      # or after `since` (a day, the invoices-since setting; nil for all).
      # In the order given.
      def self.unsynced(orders, since: nil)
        orders.select do |o|
          !o.synced? && !o.amount.nil? && !o.amount.zero? && (since.nil? || (!o.created_at.nil? && o.created_at.to_date >= since))
        end
      end

      # How to send an order: a new invoice, or an update to its invoice.
      def self.action(order) = order.xero_id ? :update : :create

      # The order's needs-update flag after sending it: cleared once it's
      # sent, as decided; set again if an update failed, as before; left as
      # it was if creating the invoice failed.
      def self.needs_xero_update_after(order, succeeded:)
        return false if succeeded
        action(order) == :update || order.needs_xero_update
      end

      # The message after sending orders: sent, the number tried; still
      # unsynced, the number still to send afterwards.
      def self.sync_message(sent:, still_unsynced:)
        if still_unsynced.positive?
          [:error, "#{still_unsynced} #{still_unsynced == 1 ? 'order' : 'orders'} failed to sync to Xero"]
        else
          [:notice, "Synced #{sent - still_unsynced} orders to Xero."]
        end
      end

      # When the payment sync looks back to: the start of the last sync
      # that finished, or a week ago the first time.
      def self.payments_since(last_completed_at, now: Time.now) = last_completed_at || (now - FIRST_LOOK_BACK)

      # A payment from Xero: its id, the invoice it pays, and the code of
      # the account it went into.
      Payment = Data.define(:payment_id, :invoice_id, :account_code)

      # One payment that matched an order, as the sync records it, and
      # whether to mark the order paid: `pay` is [method, date] or nil.
      Match = Data.define(:order_id, :payment_id, :invoice_id, :pay)

      # The payments matched to orders by invoice, in Xero's order. An
      # order is marked paid when its invoice is fully paid and, as
      # decided, it isn't paid already, with the method its account gives
      # (PaymentMethods) and the date the invoice was fully paid.
      # orders_by_xero_id: invoice id => Order. fully_paid_on: invoice id
      # => the date its invoice was fully paid, or nil.
      def self.matches(payments, orders_by_xero_id:, fully_paid_on:, methods:)
        payments.filter_map do |payment|
          order = orders_by_xero_id[payment.invoice_id] or next
          paid_on = fully_paid_on.call(payment.invoice_id) unless order.paid?
          Match.new(order_id: order.id, payment_id: payment.payment_id, invoice_id: payment.invoice_id,
                    pay: paid_on && [methods.for_account(payment.account_code), paid_on])
        end
      end

      # A reader, as their Xero contact needs it.
      Reader = Data.define(:name, :email, :phone, :post_line1, :post_line2, :post_city, :post_province, :post_country, :postcode)

      # The search term for finding a reader's contact in Xero: their name.
      def self.contact_search(reader) = reader.name

      # The contact to use for a reader, from the search's results: one
      # whose name and email both match theirs (ignoring case and spaces at
      # the ends), as decided; nil to make a new one.
      def self.matching_contact(contacts, reader)
        name, email = same(reader.name), same(reader.email)
        return if name.empty? || email.empty?
        contacts.find { same(_1.name) == name && same(_1.email_address) == email }
      end

      # A new contact for a reader, with the details the old code sent.
      def self.new_contact(reader)
        XeroRuby::Accounting::Contact.new(
          name: reader.name, email_address: reader.email,
          phones: [XeroRuby::Accounting::Phone.new(phone_type: XeroRuby::Accounting::Phone::DEFAULT, phone_number: reader.phone)],
          addresses: [XeroRuby::Accounting::Address.new(
            address_type: XeroRuby::Accounting::Address::STREET, address_line1: reader.post_line1,
            address_line2: reader.post_line2, city: reader.post_city, region: reader.post_province,
            country: reader.post_country, postal_code: reader.postcode
          )]
        )
      end

      def self.same(value) = value.to_s.strip.downcase
      private_class_method :same
    end
  end
end
