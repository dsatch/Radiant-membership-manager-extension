require "bigdecimal"

module RadiantMembershipManager
  # Online payments, through whichever payment provider an organisation
  # installs. The old code called Windcave's PxPay 1.0 directly (NZFFA's
  # lib/px_pay_party.rb, bf0b6f3), from the membership manager and the
  # conference; now a provider is a gem that answers two calls:
  #
  #   start(amount:, reference:, return_url:, notification_url: nil)
  #     sends the member to the provider to pay: returns a Start, whose
  #     url is the provider's payment page.
  #   result(params)
  #     what the provider says happened, from the parameters it sends the
  #     member back with (or notifies the site with): returns a Result.
  #
  # A provider gem registers itself when the site loads it (register), and
  # the membership.payment_provider setting picks one of those registered,
  # or none (Dean, 21 December 2026). radiant-windcave is the provider
  # NZFFA and Specialty Timbers use. With none chosen, the site takes no
  # online payments (None).
  module OnlinePayments
    # key: what the setting stores, such as "windcave". name: what the
    # Settings screen's menu shows. build: makes the provider when a
    # payment needs it, so it reads its settings and credentials then.
    # settings: the keys of its own Radiant settings, which the reader's
    # settings page shows with the other payment settings (Dean, 27
    # December 2026).
    Provider = Data.define(:key, :name, :build, :settings)
    # id: the provider's own id for the payment, if it has one.
    Start = Data.define(:url, :id)

    # reference: what start was given ("Order:7"). paid: whether the
    # payment went through. amount: what was paid, a BigDecimal.
    # message: the provider's words for the outcome, for the logs.
    Result = Data.define(:reference, :paid, :amount, :message)

    class NotAvailable < StandardError; end

    # The site takes no online payments: members pay another way, and the
    # online payment link is hidden.
    class None
      def available? = false

      def start(**) = raise(NotAvailable, "This site takes no online payments")

      def result(_params) = raise(NotAvailable, "This site takes no online payments")
    end

    class << self
      # A provider set directly, in place of the setting's (for tests).
      attr_writer :gateway

      # Gives the key of the provider the site chose: the engine reads the
      # membership.payment_provider setting.
      attr_writer :choice

      # Adds a provider the site can choose. A provider gem calls this when
      # it loads, with a block that makes the provider.
      def register(key, name:, settings: [], &build)
        key = key.to_s
        raise ArgumentError, "a payment provider's key is lowercase letters, digits and _, not #{key.inspect}" unless key.match?(/\A[a-z0-9_]+\z/)
        raise ArgumentError, "#{name} needs a block that makes the provider" unless build

        providers[key] = Provider.new(key:, name:, build:, settings: settings.map(&:to_s).freeze)
      end

      # The registered providers, by key.
      def providers = (@providers ||= {})

      # The chosen provider's key, or nil for none.
      def chosen = @choice&.call.to_s.strip.then { _1.empty? ? nil : _1 }

      # The provider to pay through: one set directly, else the chosen
      # one, made afresh so a change of setting counts at once. None if
      # nothing is chosen, or what's chosen isn't installed (anymore).
      def gateway
        return @gateway if @gateway

        provider = providers[chosen]
        provider ? provider.build.call : None.new
      end

      # Forgets what was set directly, chosen and registered (for tests).
      def reset!
        @gateway = @choice = @providers = nil
      end

      def available? = gateway.respond_to?(:available?) ? gateway.available? : true

      # Starts paying for an order online, with the reference the order
      # pages use ("Order:id").
      def start_order(order_id, amount:, return_url:, notification_url: nil)
        gateway.start(amount: BigDecimal(amount.to_s), reference: OrderPayment.merchant_reference(order_id),
                      return_url:, notification_url:)
      end

      # The order a provider's answer is about, and whether it is now paid,
      # as before: the order is paid if the provider says the payment went
      # through. nil if the answer isn't about an order.
      def order_result(params)
        result = gateway.result(params)
        id = OrderPayment.order_id(result.reference)
        id && [id, result]
      end

      # What to do with a provider's answer about an order:
      #   :pay           mark the order paid.
      #   :already_paid  nothing: a provider may tell the site twice, when
      #                  the member comes back and in a notification
      #                  behind the scenes (the old code paid the order,
      #                  and sent its emails, each time).
      #   :not_paid      the payment didn't go through.
      #   :wrong_amount  the payment went through for a different amount
      #                  from the order's, so the order isn't marked paid
      #                  and the office should look into it (the old code
      #                  didn't compare them).
      def outcome(result, order_amount:, already_paid:)
        return :not_paid unless result.paid
        return :already_paid if already_paid
        return :wrong_amount unless BigDecimal(result.amount.to_s) == BigDecimal(order_amount.to_s)

        :pay
      end
    end
  end
end
