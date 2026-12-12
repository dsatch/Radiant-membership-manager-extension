module RadiantMembershipManager
  module Xero
    # Works out how an order was paid from the Xero account a payment went
    # into, e.g. { "1-1000" => "Direct Debit", "1-1180" => "Cheque" }. The
    # old code had NZFFA's bank account codes written in.
    class PaymentMethods
      METHODS = ["Direct Debit", "Direct Credit", "Credit Card", "Cheque", "Cash", "Online", "NoCharge"].freeze

      attr_reader :by_account_code, :default

      def initialize(by_account_code: {}, default: "Credit Card")
        @by_account_code = by_account_code.transform_keys(&:to_s).freeze
        (@by_account_code.values + [default]).each do |method|
          raise ArgumentError, "#{method.inspect} is not a payment method" unless METHODS.include?(method)
        end
        @default = default
      end

      def for_account(code)
        by_account_code.fetch(code.to_s, default)
      end
    end
  end
end
