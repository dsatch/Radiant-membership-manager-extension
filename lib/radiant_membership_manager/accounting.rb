module RadiantMembershipManager
  # The organisation's accounting system, if it has one that orders are sent
  # to (Dean, 27 December 2026). An accounting system is an extension of its
  # own, as a payment provider is (OnlinePayments): radiant-xero is Xero's.
  # Installing one is choosing it, so a site has one or none.
  #
  # The membership manager keeps what any accounting system needs: account
  # codes on levels, levies, products and the like, and on each order the
  # id its invoice has in the accounts (Order#accounts_id) and whether it
  # has changed since it was sent (Order#needs_accounts_update). The columns
  # are orders.xero_id and orders.needs_xero_update, their old names.
  #
  # The extension sends orders, and when the accounts show one has been
  # paid, calls Order#paid!. With none installed, orders stay on the site
  # and nothing mentions accounts.
  module Accounting
    # What an accounting extension gives: a class of its own, below this
    # one. As it stands, it's no accounting system at all.
    class System
      # Its name, for headings, such as "Xero".
      def name = nil

      # Whether it can be used: the site has what it needs to connect, such
      # as its credentials. Guided setup then asks for account codes.
      def ready? = false

      # Called when an order has been made, to send it. An error is logged,
      # and never stops the order being made.
      def order_made(order) = nil

      # The keys of its own Radiant settings, shown under its name on the
      # reader's settings page, and those of them that are several lines.
      def settings = []
      def multiline_settings = []

      # What's wrong with a value for one of its settings, or nil.
      def problem(key, value) = nil

      # The boxes it adds to guided setup's question about the accounts, as
      # the answer's name => its setting's key, and the partial that draws
      # them, if there are any.
      def setup_fields = {}
      def setup_partial = nil

      # The partial that lists how to connect it, as <li>s, for guided
      # setup's page on how people pay.
      def connect_partial = nil
    end

    NONE = System.new.freeze

    class << self
      # The extension calls this when it loads.
      def use(system) = @current = system

      def current = @current || NONE
      def installed? = !current.equal?(NONE)

      # Forgets it (for tests).
      def reset! = @current = nil
    end
  end
end
