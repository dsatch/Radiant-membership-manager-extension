module RadiantMembershipManager
  # An accounting system for the tests, standing in for an extension such
  # as radiant-xero. Its settings are two of Radiant's own.
  class Ledger < Accounting::System
    attr_reader :orders
    attr_accessor :fails

    def initialize(ready: true)
      @ready = ready
      @orders = []
    end

    def name = "Ledger"
    def ready? = @ready

    def order_made(order)
      raise "the ledger is closed" if fails

      @orders << order
    end

    def settings = %w[site.title site.host]
    def multiline_settings = %w[site.host]
    def problem(_key, value) = ("must be in capitals" unless value == value.upcase)
    def setup_fields = { "ledger_title" => "site.title" }
  end
end
