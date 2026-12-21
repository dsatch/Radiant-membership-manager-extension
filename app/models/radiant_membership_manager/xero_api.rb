module RadiantMembershipManager
  # Talking to the organisation's Xero, with xero-ruby (Xero's official
  # SDK), for the Xero admin page, sending orders and the payment sync. In
  # place of the old XeroConnection (xeroizer).
  #
  # The Xero app's client id and secret are in Rails' encrypted
  # credentials (xero: client_id, client_secret); the connection's tokens
  # and Xero organisation are in XeroConnection, encrypted. The tokens are
  # renewed from the refresh token when they've run out, as before, and
  # kept with the new refresh token Xero gives each time.
  #
  # Every call raises XeroApi::Error when Xero refuses it or can't be
  # reached, or when there's no connection.
  class XeroApi
    class Error < StandardError; end

    # Where Xero sends the office back after signing in: the site's own
    # address for it, which the organisation's Xero app must list as a
    # redirect URI (Dean, 21 December 2026: a new address, under the Xero
    # page).
    CALLBACK_PATH = "/admin/readers/xero/callback"

    # How the engine makes xero-ruby's client; tests give a fake.
    class_attribute :client_factory, default: ->(credentials) { XeroRuby::ApiClient.new(credentials:) }

    # Where the Xero app's credentials come from; tests give their own.
    class_attribute :credentials_source, default: -> { Rails.application.credentials.xero }

    def self.credentials = credentials_source.call.to_h.symbolize_keys
    def self.configured? = credentials[:client_id].present? && credentials[:client_secret].present?

    attr_reader :connection

    # redirect_uri: the callback's full address on this site. state: the
    # value the sign-in carries, checked when Xero sends the office back.
    def initialize(redirect_uri: nil, state: nil, connection: XeroConnection.current)
      @redirect_uri = redirect_uri
      @state = state
      @connection = connection
    end

    # The address to sign in to Xero at.
    def authorization_url = client.authorization_url

    # From Xero's callback: the tokens for the code it gave, and the Xero
    # organisation just connected (the one most recently connected, if
    # the app has several), kept as the connection.
    def connect!(params)
      token_set = guarded { client.get_token_set_from_callback(params) }
      tenant = guarded { client.connections }.max_by { _1["updatedDateUtc"].to_s }
      raise Error, "Xero didn't say which organisation was connected" unless tenant

      @connection = (connection || XeroConnection.new).tap { keep(_1, token_set, tenant_id: tenant["tenantId"]) }
    end

    # Whether there's a working connection, renewing it from the refresh
    # token if it's run out (XeroConnection.verify, before).
    def active?
      return false unless connection
      return true if connection.active?
      return false if connection.refresh_token.blank?

      keep(connection, guarded { client.refresh_token_set(refresh_token: connection.refresh_token) })
      connection.active?
    rescue Error
      false
    end

    # Payments recorded in Xero since the given time, as the sync needs
    # them. The account each went into comes from payment_account_code:
    # Xero's list of payments doesn't say, as the old code found.
    def payments_since(time)
      accounting { _1.get_payments(tenant_id, if_modified_since: time) }.payments.to_a.filter_map do |payment|
        next unless payment.invoice&.invoice_id

        Xero::Sync::Payment.new(payment_id: payment.payment_id, invoice_id: payment.invoice.invoice_id, account_code: nil)
      end
    end

    def payment_account_code(payment_id) = accounting { _1.get_payment(tenant_id, payment_id) }.payments.to_a.first&.account&.code

    # The day the invoice was fully paid, or nil.
    def fully_paid_on(invoice_id) = invoice(invoice_id)&.fully_paid_on_date

    def invoice(invoice_id) = accounting { _1.get_invoice(tenant_id, invoice_id) }.invoices.to_a.first

    # Sends a new invoice; gives its id.
    def create_invoice(invoice)
      created = accounting { _1.create_invoices(tenant_id, XeroRuby::Accounting::Invoices.new(invoices: [invoice])) }.invoices.to_a.first
      created&.invoice_id or raise Error, "Xero didn't create the invoice"
    end

    def update_invoice(invoice)
      accounting { _1.update_invoice(tenant_id, invoice.invoice_id, XeroRuby::Accounting::Invoices.new(invoices: [invoice])) }
    end

    # Contacts found by a search term, such as a reader's name.
    def contacts(search_term) = accounting { _1.get_contacts(tenant_id, search_term:) }.contacts.to_a

    # Sends a new contact; gives its id.
    def create_contact(contact)
      created = accounting { _1.create_contacts(tenant_id, XeroRuby::Accounting::Contacts.new(contacts: [contact])) }.contacts.to_a.first
      created&.contact_id or raise Error, "Xero didn't create the contact"
    end

    private

    def client
      @client ||= begin
        raise Error, "The Xero app's client id and secret aren't in the site's credentials" unless self.class.configured?

        client_factory.call(client_id: self.class.credentials[:client_id], client_secret: self.class.credentials[:client_secret],
                            redirect_uri: @redirect_uri, scopes: Xero::Sync::SCOPES, state: @state)
      end
    end

    def tenant_id = connection.tenant_id

    # A call to Xero's accounting API, with a working connection.
    def accounting
      raise Error, Xero::Sync::NO_CONNECTION unless active?

      client.set_token_set(access_token: connection.access_token, refresh_token: connection.refresh_token)
      guarded { yield client.accounting_api }
    end

    # Keeps a token set Xero gave: the tokens, and when the access token
    # runs out.
    def keep(record, token_set, tenant_id: record.tenant_id)
      token_set = token_set.to_h.with_indifferent_access
      record.update!(tenant_id:, access_token: token_set[:access_token],
                     refresh_token: token_set[:refresh_token].presence || record.refresh_token,
                     expires_at: Time.current.to_i + token_set[:expires_in].to_i)
    end

    def guarded
      yield
    rescue Error
      raise
    rescue XeroRuby::ApiError => e
      raise Error, self.class.reason(e)
    rescue StandardError => e
      raise Error, e.message
    end

    # What Xero said was wrong: its validation message or detail when it
    # gave one, otherwise the error's first line (xero-ruby adds the
    # status, headers and body after it).
    def self.reason(error)
      body = JSON.parse(error.response_body.to_s) rescue nil
      detail = body.dig("Elements", 0, "ValidationErrors", 0, "Message") || body["Detail"] || body["Message"] if body.is_a?(Hash)
      detail.presence || error.message.to_s.lines.first.to_s.strip
    end
  end
end
