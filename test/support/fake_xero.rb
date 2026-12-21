require "xero-ruby"

module RadiantMembershipManager
  # A stand-in for xero-ruby's ApiClient and accounting API, holding what a
  # Xero organisation would, for the engine's Xero tests. Test values only.
  class FakeXero
    attr_reader :credentials, :token_set, :invoices, :contacts, :created_contacts, :payments, :calls
    attr_accessor :refresh_fails, :refuse

    def initialize
      @invoices = {}
      @contacts = []
      @created_contacts = []
      @payments = []
      @calls = []
      @refresh_fails = false
      @refuse = nil
    end

    # What XeroApi.client_factory gives: this fake, with the credentials.
    def factory = ->(credentials) { @credentials = credentials; self }

    def authorization_url = "https://login.xero.com/identity/connect/authorize?client_id=#{credentials[:client_id]}&state=#{credentials[:state]}"

    def get_token_set_from_callback(params)
      raise StandardError, "state mismatch" unless params["state"] == credentials[:state]
      raise XeroRuby::ApiError.new(code: 400, message: "invalid_grant") unless params["code"] == "good-code"

      { "access_token" => "access-1", "refresh_token" => "refresh-1", "expires_in" => 1800, "token_type" => "Bearer" }
    end

    def connections = [{ "tenantId" => "older-org", "updatedDateUtc" => "2025-03-01T00:00:00" },
                       { "tenantId" => "tenant-1", "updatedDateUtc" => "2026-12-21T08:00:00" }]

    def refresh_token_set(token_set)
      @calls << [:refresh, token_set[:refresh_token]]
      raise XeroRuby::ApiError.new(code: 400, message: "invalid_grant") if refresh_fails

      { "access_token" => "access-2", "refresh_token" => "refresh-2", "expires_in" => 1800 }
    end

    def set_token_set(token_set) = @token_set = token_set
    def accounting_api = self

    # The accounting API.
    def get_payments(tenant_id, opts = {})
      call(:get_payments, tenant_id, opts[:if_modified_since])
      XeroRuby::Accounting::Payments.new(payments: payments.map do |p|
        XeroRuby::Accounting::Payment.new(payment_id: p[:payment_id], invoice: XeroRuby::Accounting::Invoice.new(invoice_id: p[:invoice_id]))
      end)
    end

    def get_payment(tenant_id, payment_id)
      call(:get_payment, tenant_id, payment_id)
      p = payments.find { _1[:payment_id] == payment_id }
      XeroRuby::Accounting::Payments.new(payments: [XeroRuby::Accounting::Payment.new(payment_id:, account: XeroRuby::Accounting::Account.new(code: p[:account_code]))])
    end

    def get_invoice(tenant_id, invoice_id)
      call(:get_invoice, tenant_id, invoice_id)
      XeroRuby::Accounting::Invoices.new(invoices: [invoices.fetch(invoice_id)])
    end

    def create_invoices(tenant_id, wrapped)
      call(:create_invoices, tenant_id)
      invoice = wrapped.invoices.first
      invoice.invoice_id = "inv-#{invoices.size + 1}"
      invoices[invoice.invoice_id] = invoice
      XeroRuby::Accounting::Invoices.new(invoices: [invoice])
    end

    def update_invoice(tenant_id, invoice_id, wrapped)
      call(:update_invoice, tenant_id, invoice_id)
      update = wrapped.invoices.first
      invoices[invoice_id].due_date = update.due_date
      invoices[invoice_id].line_items = update.line_items
      XeroRuby::Accounting::Invoices.new(invoices: [invoices[invoice_id]])
    end

    def get_contacts(tenant_id, opts = {})
      call(:get_contacts, tenant_id, opts[:search_term])
      XeroRuby::Accounting::Contacts.new(contacts: contacts.select { _1.name.to_s.downcase.include?(opts[:search_term].to_s.downcase) })
    end

    def create_contacts(tenant_id, wrapped)
      call(:create_contacts, tenant_id)
      contact = wrapped.contacts.first
      contact.contact_id = "contact-#{created_contacts.size + 1}"
      created_contacts << contact
      XeroRuby::Accounting::Contacts.new(contacts: [contact])
    end

    private

    def call(name, *args)
      @calls << [name, *args]
      raise XeroRuby::ApiError.new(code: 400, message: refuse) if refuse
    end
  end
end
