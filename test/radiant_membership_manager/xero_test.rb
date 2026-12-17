require "test_helper"

class XeroTest < Minitest::Test
  include MembershipFixtures

  def builder = Xero::InvoiceBuilder.new

  def draft(term)
    Surcharge.new(rate: "0.023", account_code: "6-1180")
      .apply(calculator.quote(term:, level: "medium", add_ons: ["directory"]))
  end

  def test_an_invoice_for_this_year
    invoice = builder.build(draft(Term.year(2026)), term: Term.year(2026), contact_id: "c-1",
                            invoice_number: 812, reference: "Member ID 1234", today: d("2026-06-10"))
    assert_equal ["ACCREC", "AUTHORISED", "Inclusive", "812", "Member ID 1234", "c-1"],
                 [invoice.type, invoice.status, invoice.line_amount_types, invoice.invoice_number, invoice.reference, invoice.contact.contact_id]
    assert_equal [d("2026-06-10"), d("2026-07-10")], [invoice.date, invoice.due_date]
    assert_equal [["Medium business", "4-1402", 100], ["Admin levy", "4-1000", 34],
                  ["Directory listing", "4-1500", 60], ["Card surcharge", "6-1180", BigDecimal("4.46")]],
                 invoice.line_items.map { |item| [item.description, item.account_code, item.unit_amount] }
    assert_equal [1], invoice.line_items.map(&:quantity).uniq
  end

  def test_an_advance_payment_uses_the_advance_accounts_and_is_dated_next_year
    invoice = builder.build(draft(Term.year(2027)), term: Term.year(2027), contact_id: "c-1",
                            invoice_number: 813, today: d("2026-11-20"))
    assert_equal [d("2027-01-01"), d("2027-02-01")], [invoice.date, invoice.due_date]
    assert_equal ["2-3350", "2-3300", "2-3360", "6-1180"], invoice.line_items.map(&:account_code)
  end

  def test_month_end_due_dates
    one_line = OrderDraft.new([Line.new(kind: :level, key: "s", description: "S", unit_amount: 1, account_codes: { current: "4" })])
    invoice = builder.build(one_line, term: Term.year(2026), contact_id: "c", invoice_number: 1, today: d("2026-01-31"))
    assert_equal d("2026-02-28"), invoice.due_date
  end

  def test_refunds_go_on_as_negative_lines
    paid = calculator.quote(term: Term.year(2026), level: "small").lines
    upgrade = Upgrade.new(calculator:).quote(current_lines: paid, current_term: Term.year(2026), on: d("2026-01-01"),
                                            term: Term.year(2026), level: "large")
    invoice = builder.build(upgrade, term: Term.year(2026), contact_id: "c", invoice_number: 2, today: d("2026-01-01"))
    assert_equal [["4-1403", 200], ["4-1400", -50]], invoice.line_items.map { |item| [item.account_code, item.unit_amount] }
  end

  def test_products_keep_their_quantity
    book = Product.new(id: 3, name: "Timber guide", price: "24.50", account_code: "4-3000")
    quote = calculator.quote(term: Term.year(2026), level: "small", products: { book => 2 })
    item = builder.build(quote, term: Term.year(2026), contact_id: "c", invoice_number: 3, today: d("2026-03-01")).line_items.last
    assert_equal ["Timber guide", 2, BigDecimal("24.5"), "4-3000"], [item.description, item.quantity, item.unit_amount, item.account_code]
  end

  def test_tracking_categories
    line = Line.new(kind: :add_on, key: "branch-7", description: "Branch levy", unit_amount: 15,
                    account_codes: { current: "4-1100" }, tracking: [["Branch", "Waikato"]])
    item = builder.build(OrderDraft.new([line]), term: Term.year(2026), contact_id: "c", invoice_number: 4, today: d("2026-03-01")).line_items.first
    assert_equal [["Branch", "Waikato"]], item.tracking.map { |t| [t.name, t.option] }
  end

  def test_a_line_without_an_account_is_an_error_not_left_out
    line = Line.new(kind: :level, key: "small", description: "Small", unit_amount: 50, account_codes: { advance: "2-3350" })
    error = assert_raises(Xero::InvoiceBuilder::MissingAccountCode) do
      builder.build(OrderDraft.new([line]), term: Term.year(2026), contact_id: "c", invoice_number: 5, today: d("2026-03-01"))
    end
    assert_match(/small/, error.message)
  end

  def test_the_invoice_serialises_for_the_xero_api
    hash = builder.build(draft(Term.year(2026)), term: Term.year(2026), contact_id: "c-1", invoice_number: 9, today: d("2026-06-10")).to_hash
    assert_equal "ACCREC", hash[:Type]
    assert_equal "4-1402", hash[:LineItems].first[:AccountCode]
  end

  # Order#update_xero_invoice: due a month after the order was updated,
  # or after the next financial year starts for an advance payment; the
  # lines are replaced and the date kept.
  def test_updating_an_invoice
    invoice = XeroRuby::Accounting::Invoice.new(date: d("2026-03-01"), due_date: d("2026-04-01"),
                                                line_items: [XeroRuby::Accounting::LineItem.new(description: "old")])
    builder.update(invoice, draft(Term.year(2026)), term: Term.year(2026), updated_on: Time.utc(2026, 6, 20, 23), today: d("2026-06-21"))
    assert_equal [d("2026-03-01"), d("2026-07-20")], [invoice.date, invoice.due_date]
    assert_equal ["Medium business", "Admin levy", "Directory listing", "Card surcharge"], invoice.line_items.map(&:description)
    builder.update(invoice, draft(Term.year(2027)), term: Term.year(2027), updated_on: d("2026-11-20"), today: d("2026-11-21"))
    assert_equal [d("2026-03-01"), d("2027-02-01")], [invoice.date, invoice.due_date]
    assert_equal ["2-3350", "2-3300", "2-3360", "6-1180"], invoice.line_items.map(&:account_code)
  end

  def test_payment_methods
    methods = Xero::PaymentMethods.new(by_account_code: { "1-1000" => "Direct Debit", "1-1180" => "Cheque" })
    assert_equal "Direct Debit", methods.for_account("1-1000")
    assert_equal "Cheque", methods.for_account("1-1180")
    assert_equal "Credit Card", methods.for_account("1-2000")
    assert_raises(ArgumentError) { Xero::PaymentMethods.new(by_account_code: { "1" => "Bitcoin" }) }
  end
end
