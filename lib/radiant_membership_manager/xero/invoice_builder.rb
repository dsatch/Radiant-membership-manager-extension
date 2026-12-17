require "xero-ruby"

module RadiantMembershipManager
  module Xero
    # Turns an order into a Xero sales invoice, using xero-ruby (Xero's
    # official SDK). It only builds the invoice; sending it to Xero, and
    # keeping the connection's tokens, belong to the Rails engine.
    class InvoiceBuilder
      class MissingAccountCode < Error; end

      attr_reader :financial_year, :due_in_months

      # Invoices are due a month after their date, as they always have been.
      def initialize(financial_year: FinancialYear.new, due_in_months: 1)
        @financial_year = financial_year
        @due_in_months = Integer(due_in_months)
      end

      # contact_id: the member's Xero contact. reference: shown on the
      # invoice, such as "Member ID 1234". Amounts include tax (GST), as
      # membership prices are quoted.
      def build(draft, term:, contact_id:, invoice_number:, reference: nil, today: Date.today)
        advance = financial_year.advance?(term, today:)
        date = financial_year.invoice_date(term, today:)
        XeroRuby::Accounting::Invoice.new(
          type: XeroRuby::Accounting::Invoice::ACCREC,
          status: XeroRuby::Accounting::Invoice::AUTHORISED,
          contact: XeroRuby::Accounting::Contact.new(contact_id:),
          date:,
          due_date: date >> due_in_months,
          invoice_number: invoice_number.to_s,
          reference:,
          line_amount_types: XeroRuby::Accounting::LineAmountTypes::INCLUSIVE,
          line_items: draft.lines.map { |line| line_item(line, advance:) }
        )
      end

      # Order#update_xero_invoice: an order's invoice changed to match it,
      # as before: its lines replaced, and due a month after the order was
      # last updated, or after the start of the next financial year for an
      # advance payment. Its date is left as it was.
      def update(invoice, draft, term:, updated_on:, today: Date.today)
        advance = financial_year.advance?(term, today:)
        invoice.due_date = (advance ? financial_year.invoice_date(term, today:) : updated_on.to_date) >> due_in_months
        invoice.line_items = draft.lines.map { |line| line_item(line, advance:) }
        invoice
      end

      private

      # Every line needs an account. The old code silently left out lines
      # it couldn't find one for, so invoices could come out short.
      def line_item(line, advance:)
        account_code = line.account_code(advance:)
        if account_code.blank?
          raise MissingAccountCode, "no Xero account code for #{line.kind} #{line.key.inspect} (#{line.description})"
        end
        XeroRuby::Accounting::LineItem.new(
          description: line.description,
          quantity: BigDecimal(line.quantity),
          unit_amount: line.unit_amount,
          account_code:,
          tracking: line.tracking.map { |name, option| XeroRuby::Accounting::LineItemTracking.new(name:, option:) }
        )
      end
    end
  end
end
