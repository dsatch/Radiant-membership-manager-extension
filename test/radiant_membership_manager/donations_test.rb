require "test_helper"
require "json"
require "open3"
require "rbconfig"

class DonationsTest < Minitest::Test
  include MembershipFixtures

  OLD = File.expand_path("../legacy/nzffa", __dir__)
  SNAIL = File.expand_path("../legacy/snail/lib", __dir__)
  # The member's address as the old Reader#postal_address (a Snail
  # address) printed it, and so as the reader extension will give it.
  ADDRESS = ["12 Rata St", "Wellington  6011", "NEW ZEALAND"].freeze

  # NZFFA's details, as its old receipt printed them, for the comparison.
  NZFFA = {
    "membership.name" => "New Zealand Farm Forestry Association Inc.", "membership.short_name" => "NZFFA",
    "membership.website" => "http://www.nzffa.org.nz", "membership.contact_email" => "admin@nzffa.org.nz",
    "membership.sender_email" => "noreply@nzffa.org.nz", "membership.secretary_group_id" => "219",
    "membership.postal_address" => "PO Box 10349\nWaterloo Quay\nWellington 6140\nNew Zealand",
    "membership.phone" => "+64 4 472 0432", "membership.fax" => "+64 4 473 6904",
    "membership.tax_label" => "GST#", "membership.tax_number" => "13-843-503",
    "membership.logo_url" => "http://nzffa.org.nz/images/nzffa-logo.gif",
    "membership.charity_statement" => "Note: NZFFA is a charity registered with the Charities Section of the Department of Internal Affairs and this receipt may be used to claim a tax rebate.",
    "membership.features.donations?" => "true", "membership.donations.fund_name" => "Research Fund",
    "membership.donations.account_code" => "4-2030",
    "membership.donations.signatory" => "Bruce Bulloch,\nNational Treasurer\nNZ Farm Forestry Association",
    "membership.donations.signature_url" => "http://nzffa.org.nz/images/admin/signature_treasurer.jpg"
  }.freeze

  def setup
    I18n.backend = I18n::Backend::Simple.new
    I18n.load_path = RadiantMembershipManager::LOCALE_FILES
    I18n.available_locales = [:en]
  end

  def organisation = Organisation.from_settings(NZFFA)
  def donations = Donations.new(**organisation.donations_settings)
  def calc = Levels.new([Level.new(key: "member", name: "Membership", annual_price: 80, current_account_code: "4-1400")],
                        donations:).calculator

  def receipt(amount: BigDecimal("25"), paid_on: d("2026-11-03"))
    DonationReceipt.new(organisation:, donations:, name: "Jo Bloggs", address_lines: ADDRESS,
                        email: "jo@example.org", amount:, paid_on:)
  end

  # --- the old code, side by side ---------------------------------------

  CASES = [
    # contribute, amount, donation, life member
    [true, "25.0", true, false], [true, "25.5", false, false], [true, "0.5", true, false],
    [true, "0", true, false], [false, "40", true, false], [true, "100", true, true]
  ].freeze

  # Runs NZFFA's CreateOrder, Order#needs_donation_receipt? and invoice
  # lines, and renders its receipt view with BackOfficeMailer's headers,
  # in a separate Ruby with ActiveRecord, the mailer and helpers stubbed.
  def old_results
    script = <<~'RUBY'
      require "json"
      require "date"
      require "erb"
      require "bigdecimal"
      require "active_support"
      require "active_support/core_ext"
      old, cases = ARGV[0], JSON.parse(ARGV[2])
      $LOAD_PATH.unshift(ARGV[1])
      require "snail"
      module ActiveRecord; class Base
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
      end; end
      module ActionMailer; class Base
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        attr_reader :headers
        def initialize = @headers = {}
        %i[subject recipients cc from sent_on content_type body].each { |h| define_method(h) { |v| @headers[h] = v } }
      end; end
      NzffaSettings = Struct.new(:admin_levy, :forest_size_levys, :fft_marketplace_levy).new(0, { "0 - 10" => 0 }, 0)
      class Group
        def self.find_by_name(_) = nil
        def self.tgm_groups = []
      end
      load File.join(old, "calculates_subscription_levy.rb")
      load File.join(old, "order.rb")
      load File.join(old, "create_order.rb")
      load File.join(old, "back_office_mailer.rb")
      OrderLine = Struct.new(:kind, :particular, :amount, :is_refundable, keyword_init: true)
      class Order
        attr_accessor :subscription, :amount, :paid_on
        def order_lines = (@lines ||= [])
        def add_charge(**line) = order_lines << OrderLine.new(**line)
        def advance_payment? = false
      end
      Reader = Struct.new(:life, :name, :email) do
        def is_life_member? = life
        def is_branch_life_member? = false
        def is_paid_branch_life_member? = false
        def is_complimentary_tree_grower? = false
        # The reader extension's own method, which wins over ReaderMixin's.
        def postal_address = Snail.new(line_1: "12 Rata St", line_2: nil, city: "Wellington", region: nil,
                                       postal_code: "6011", country: "New Zealand")
      end
      Subscription = Struct.new(:contribute_to_research_fund, :amount, :research_fund_contribution_is_donation, :reader) do
        alias_method :contribute_to_research_fund?, :contribute_to_research_fund
        alias_method :research_fund_contribution_is_donation?, :research_fund_contribution_is_donation
        def research_fund_contribution_amount = contribute_to_research_fund ? amount : 0
        def main_branch = nil
        def main_branch_name = nil
        def branches = []
        def action_groups = []
        def ha_of_planted_trees = "0 - 10"
        def receive_tree_grower_magazine? = false
        def belongs_to_fft = false
        def length_in_years = 1
      end
      class Invoice
        def lines = (@lines ||= [])
        def add_line_item(**line) = (lines << line) && Object.new.tap { |li| def li.add_tracking(**) = nil }
      end
      class View
        def initialize(order, reader) = (@order, @reader = order, reader)
        def image_tag(src) = %(<img src="#{src}" />)
        def simple_format(text) = "<p>#{text.gsub("\n", "<br />\n")}</p>"
        def render(template) = ERB.new(template).result(binding)
      end
      template = File.read(File.join(old, "donation_receipt_to_member.text.html.erb"))
      out = cases.map do |contribute, amount, donation, life|
        reader = Reader.new(life, "Jo Bloggs", "jo@example.org")
        sub = Subscription.new(contribute, BigDecimal(amount), donation, reader)
        order = CreateOrder.from_subscription(sub)
        order.paid_on = Date.new(2026, 11, 3)
        invoice = Invoice.new
        order.add_order_lines_to_invoice(invoice)
        line = order.order_lines.find { |l| l.kind == "research_fund_contribution" }
        mail = BackOfficeMailer.new.tap { |m| m.donation_receipt_to_member(order) }.headers
        { "line" => line && [line.particular, format("%.2f", line.amount), line.is_refundable],
          "invoice" => invoice.lines.select { |l| l[:account_code] == "4-2030" }.map { |l| [l[:description], l[:account_code], format("%.2f", l[:unit_amount])] },
          "receipt" => order.needs_donation_receipt?,
          "mail" => mail.slice(:subject, :recipients, :cc, :from).transform_keys(&:to_s),
          "html" => View.new(order, reader).render(template) }
      end
      puts JSON.generate(out)
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-E", "UTF-8:UTF-8", "-e", script, OLD, SNAIL, JSON.generate(CASES))
    assert status.success?, err
    JSON.parse(out.force_encoding(Encoding::UTF_8))
  end

  # The text of an HTML page, one line per line or paragraph.
  def text(html) = html.gsub(/<br\s*\/?>|<\/(p|h1|h2)>/, "\n").gsub(/<[^>]+>/, "").lines.map(&:strip).reject(&:empty?)

  def test_contributions_and_receipts_as_nzffa_did
    old_results.zip(CASES).each do |old, (contribute, amount, donation, life)|
      draft = calc.quote(term: Term.year(2027), base_subscription_free: life, contribution: (BigDecimal(amount) if contribute))
      line = draft.lines.find { |l| l.key == "contribution" }
      if line
        assert_equal old["line"], [donation ? "donation" : "payment", format("%.2f", line.amount), line.refundable], "line #{amount}"
      else
        assert_nil old["line"], "line #{amount}"
      end
      assert_equal old["invoice"], [line].compact.map { |l| [l.description, l.account_code(advance: false), format("%.2f", l.amount)] }
      # Fixed: any donation over 0 gets a receipt, not only a whole dollar or more.
      expected = contribute && donation && BigDecimal(amount).positive?
      assert_equal old["receipt"], expected && BigDecimal(amount) >= 1, "the old check #{amount}" if contribute
      assert_equal expected, donations.receipt?(amount: (BigDecimal(amount) if contribute), donation:), "receipt? #{amount}"
      r = receipt(amount: contribute ? BigDecimal(amount) : 0) # the old amount was 0 without a contribution
      assert_equal old["mail"], { "subject" => r.subject, "recipients" => r.to, "cc" => r.cc, "from" => r.from }
      assert_equal with_cents(text(old["html"]), r.amount), receipt_text(r), "receipt #{amount}"
    end
  end

  # The old receipt's lines with the cents fix applied: it showed whole
  # dollars and ".00".
  def with_cents(lines, amount)
    lines.map { _1.sub("$ #{amount.to_i}.00 ", "$ #{format('%.2f', amount)} ") }
  end

  # The receipt's lines in the old view's order, for the comparison.
  def receipt_text(r)
    head = r.letterhead
    [head[:name], *head[:address], *head[:contact], r.heading, *r.recipient_lines, r.acknowledgement,
     *r.signatory_lines, r.charity_statement]
  end

  def test_the_old_receipt_printed_the_readers_formatted_address
    assert_includes old_results.first["html"], "Jo Bloggs<br />\n12 Rata St<br />\nWellington  6011<br />\nNEW ZEALAND"
    assert_equal ["Jo Bloggs", *ADDRESS], receipt.recipient_lines
  end

  def test_the_side_by_side_test_notices_a_changed_receipt
    old = text(old_results.first["html"])
    I18n.t("radiant_membership_manager.donations.receipt.heading") # load the files first
    I18n.backend.store_translations(:en, radiant_membership_manager: { donations: { receipt: { heading: "DONATION RECEIPT" } } })
    refute_equal old, receipt_text(receipt)
  end

  # Runs the old admin screen's create and update with an order that is
  # paid but has no donation, and lists the receipts each sent.
  def old_admin_receipts
    script = <<~'RUBY'
      require "json"
      module Admin; class ResourceController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        attr_accessor :params
        def flash = (@flash ||= {})
        def redirect_to(*) = nil
        def render(*) = nil
        def admin_order_path(*) = nil
      end; end
      SENT = []
      class BackOfficeMailer
        def self.deliver_donation_receipt_to_member(order) = SENT << order.name
      end
      class AppliesSubscriptionGroups
        def self.apply(*) = nil
      end
      # A paid order for a subscription with no contribution.
      class Order
        attr_reader :name
        def initialize(attrs = {}) = @name = attrs.fetch("name", "order")
        def self.find(_) = new("name" => "marked paid").tap { |o| o.instance_variable_set(:@unpaid, true) }
        def save = true
        def paid? = !@unpaid
        def update_attributes(*) = @unpaid = false
        def needs_donation_receipt? = false
        def subscription = nil
        def reader = nil
      end
      load ARGV[0]
      created = Admin::OrdersController.new.tap { |c| c.params = { order: { "name" => "created paid" } } }
      created.create
      updated = Admin::OrdersController.new.tap { |c| c.params = { id: 1, order: { "paid_on" => "2026-11-03" } } }
      updated.update
      puts JSON.generate(SENT)
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, File.join(OLD, "admin_orders_controller.rb"))
    assert status.success?, err
    JSON.parse(out)
  end

  def test_the_old_admin_screen_sent_a_receipt_for_any_order_it_created_paid
    assert_equal ["created paid"], old_admin_receipts, "marking an order paid checked; creating one paid didn't"
  end

  # Fixed: every way of paying builds the receipt through the check.
  def test_no_receipt_without_a_donation
    args = { organisation:, name: "Jo Bloggs", address_lines: [], email: "jo@example.org", paid_on: d("2026-11-03") }
    assert_nil donations.receipt_for(amount: nil, donation: false, **args), "no contribution"
    assert_nil donations.receipt_for(amount: BigDecimal(40), donation: false, **args), "a payment, not a donation"
    assert_nil donations.receipt_for(amount: 0, donation: true, **args), "nothing given"
    r = donations.receipt_for(amount: BigDecimal("40.25"), donation: true, **args)
    assert_match "$ 40.25 on 03 Nov 2026", r.acknowledgement
    assert_equal ["jo@example.org"], r.to
  end

  # --- the feature ------------------------------------------------------

  def test_the_receipt_shows_cents
    assert_match "$ 25.50 on 03 Nov 2026", receipt(amount: BigDecimal("25.50")).acknowledgement
    assert_match "$ 25.00 on 03 Nov 2026", receipt(amount: 25).acknowledgement
    assert donations.receipt?(amount: BigDecimal("0.50"), donation: true), "under a dollar gets one too"
    refute donations.receipt?(amount: 0, donation: true)
    refute donations.receipt?(amount: 10, donation: false), "a payment, not a donation"
  end

  def test_the_old_receipt_dropped_cents
    assert_includes old_results[1]["html"], "$ 25.00 on"
  end

  def test_a_contribution_is_charged_as_entered
    draft = calc.quote(term: Term.new(begins_on: d("2026-06-20"), expires_on: d("2026-12-31")), contribution: 30)
    assert_equal({ "member" => BigDecimal(40), "contribution" => BigDecimal(30) }, amounts(draft))
    refute draft.lines.find { _1.key == "contribution" }.refundable
  end

  def test_no_contribution_no_line
    assert_equal ["member"], calc.quote(term: Term.year(2027)).lines.map(&:key)
  end

  def test_contributions_need_donations_switched_on
    off = Levels.new([Level.new(key: "member", name: "Membership", annual_price: 80, current_account_code: "4-1400")]).calculator
    assert_raises(PriceCalculator::InvalidChoice) { off.quote(term: Term.year(2027), contribution: 10) }
    assert_raises(PriceCalculator::InvalidChoice) { calc.quote(term: Term.year(2027), contribution: -1) }
  end

  def test_settings_needed_when_donations_are_on
    errors = Organisation.errors(NZFFA.merge("membership.donations.fund_name" => "", "membership.donations.account_code" => " ")).to_h
    assert_match "when donations are on", errors["membership.donations.fund_name"]
    assert_match "when donations are on", errors["membership.donations.account_code"]
    assert_empty Organisation.errors(NZFFA.merge("membership.features.donations?" => "false", "membership.donations.fund_name" => ""))
    assert_nil Organisation.from_settings(NZFFA.merge("membership.features.donations?" => "false")).donations_settings
  end

  def test_another_organisation
    o = Organisation.from_settings(NZFFA.merge("membership.name" => "Example Trust", "membership.short_name" => "ET",
                                               "membership.donations.fund_name" => "Planting Fund", "membership.fax" => ""))
    r = DonationReceipt.new(organisation: o, donations: Donations.new(**o.donations_settings), name: "A", address_lines: [],
                            email: "a@example.org", amount: 10, paid_on: d("2027-01-05"))
    assert_equal "This formally acknowledges your donation of $ 10.00 on 05 Jan 2027 to the ET Planting Fund.", r.acknowledgement
    assert_equal "Thank you for your planting fund contribution! Here is your donation receipt.", r.subject
    refute r.letterhead[:contact].any? { _1.start_with?("Fax") }
  end
end
