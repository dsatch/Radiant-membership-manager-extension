require "test_helper"
require "json"
require "open3"
require "rbconfig"

# Runs NZFFA's Xero admin code (test/legacy/nzffa/xero: Admin::XeroController,
# Admin::Xero::OrdersController, XeroSync and XeroOrderSync, with Order's
# paid!, create_xero_invoice and update_xero_invoice and ReaderMixin's
# get_contact_id taken from the old files) against a stand-in for Xero, and
# compares what the port decides.
class XeroSyncTest < Minitest::Test
  OLD = File.expand_path("../legacy/nzffa", __dir__)
  S = RadiantMembershipManager::Xero::Sync
  NOW = Time.utc(2026, 6, 15, 12)

  # Orders to send: id, xero id, needs update, amount, created, and how
  # Xero answers (:ok or :fail).
  ORDERS = [
    [1, nil, false, 70, "2026-03-01", :ok],
    [2, nil, false, 0, "2026-03-02", :ok],
    [3, "inv-3", false, 70, "2026-03-03", :ok],
    [4, "inv-4", true, 70, "2026-03-04", :ok],
    [5, "inv-5", true, 70, "2026-03-05", :fail],
    [6, nil, false, 70, "2019-12-31", :ok],
    [7, nil, false, nil, "2026-03-07", :ok],
    [8, nil, false, 70, "2026-03-08", :fail],
    [9, nil, false, -12.5, "2026-03-09", :ok],
    [10, nil, false, 70, "2020-01-01", :ok],
    [11, nil, true, 70, "2026-03-11", :ok],
    [12, nil, true, 70, "2026-03-12", :fail]
  ].freeze

  # Payments in Xero: id, invoice, account, modified; and the invoices:
  # id => [order id, order paid on, order method, fully paid on].
  PAYMENTS = [
    ["pay-1", "inv-a", "1-1000", "2026-06-10"],
    ["pay-2", "inv-b", "1-1000", "2026-06-11"],
    ["pay-3", "inv-c", "1-1180", "2026-06-12"],
    ["pay-4", "inv-z", "1-1000", "2026-06-12"],
    ["pay-5", "inv-a", "1-1000", "2026-05-01"],
    ["pay-6", "inv-d", "9-9999", "2026-06-13"]
  ].freeze
  INVOICES = {
    "inv-a" => [20, nil, nil, "2026-06-10"],
    "inv-b" => [21, nil, nil, nil],
    "inv-c" => [22, "2026-05-30", "Online", "2026-06-12"],
    "inv-d" => [23, nil, nil, "2026-06-13"]
  }.freeze
  LAST_SYNC = "2026-06-08T07:02:00Z"

  READER = { "name" => "Pat Brown", "email" => "pat@example.nz", "phone" => "07 555 0101", "post_line1" => "1 Pine Road",
             "post_line2" => "Unit 2", "post_city" => "Taupo", "post_province" => "Waikato", "post_country" => "New Zealand",
             "postcode" => "3330" }.freeze

  def old_script
    <<~'RUBY'
      require "json"; require "date"; require "time"
      require "active_support"
      require "active_support/core_ext/object/blank"
      require "active_support/core_ext/object/try"
      require "active_support/core_ext/integer/time"
      require "active_support/core_ext/numeric/time"
      require "active_support/core_ext/date/calculations"
      require "active_support/core_ext/time/calculations"
      legacy, input = ARGV[0], JSON.parse(ARGV[1])
      LEGACY = legacy
      NOW = Time.utc(2026, 6, 15, 12)
      class Time; def self.now = NOW; end
      class Date; def self.today = NOW.to_date; end
      module Xeroizer; class XeroizerError < StandardError; end; end
      module Rails; LOGGER = Object.new; def LOGGER.warn(*) = nil; def self.logger = LOGGER; end
      LOG = []

      # A stand-in for Xero, through Xeroizer's calls.
      class Fake
        class Item
          attr_reader :attrs
          def initialize(attrs) = @attrs = attrs
          def method_missing(name, *args)
            key = name.to_s
            key.end_with?("=") ? attrs[key.chomp("=")] = args.first : attrs[key]
          end
          def respond_to_missing?(*) = true
          def id = attrs["id"]
        end
        def initialize(data) = @data = data
        def Payment = PaymentApi.new(@data)
        def Invoice = InvoiceApi.new(@data)
        def Contact = ContactApi.new(@data)
        class PaymentApi
          def initialize(data) = @data = data
          def all(modified_since:)
            @data["payments"].select { Time.parse(_1[3] + "T00:00:00Z") >= modified_since }
                             .map { |id, inv, _, _| Item.new("id" => id, "invoice_id" => inv) }
          end
          def find(id)
            row = @data["payments"].find { _1[0] == id }
            Item.new("id" => id, "account" => Item.new("code" => row[2]))
          end
        end
        class InvoiceApi
          def initialize(data) = @data = data
          def find(id)
            fully = @data["invoices"][id]&.at(3)
            inv = Item.new("id" => id, "fully_paid_on_date" => fully && Date.parse(fully), "line_items" => [])
            fail_on = @data["fail"]
            inv.define_singleton_method(:save) { raise Xeroizer::XeroizerError if fail_on.include?(id); LOG << "updated #{id}"; true }
            inv
          end
          def build(attrs)
            number = attrs[:invoice_number]
            fail_on = @data["fail"]
            inv = Item.new("line_items" => [])
            inv.define_singleton_method(:save) { raise Xeroizer::XeroizerError if fail_on.include?(number); attrs_set("id", "inv-#{number}"); LOG << "created #{number}"; true }
            inv.define_singleton_method(:attrs_set) { |k, v| self.attrs[k] = v }
            inv
          end
        end
        class ContactApi
          def initialize(data) = @data = data
          def all(where:)
            name = where[/\AName=="(.*)"\z/, 1]
            @data["contacts"].select { _1["name"] == name }.map { Item.new("contact_id" => _1["id"]) }
          end
          def find(id) = Item.new("contact_id" => id)
          def build(attrs)
            c = Item.new(attrs.transform_keys(&:to_s).merge("phones" => [], "addresses" => []))
            c.define_singleton_method(:add_phone) { |h| c.attrs["phones"] << h.transform_keys(&:to_s) }
            c.define_singleton_method(:add_address) { |h| c.attrs["addresses"] << h.transform_keys(&:to_s) }
            c.define_singleton_method(:save) { c.attrs["contact_id"] = "new-contact"; LOG << "contact #{c.attrs.to_json}"; true }
            c
          end
        end
      end
      module XeroConnection
        class << self
          attr_accessor :client, :active, :refreshes
          def verify = true
          def still_active? = active
          def reconnect_from_refresh_token = (self.active = refreshes)
          def authorize_url = "https://login.xero.com/authorize"
        end
      end
      module BackOfficeMailer
        def self.method_missing(name, order) = LOG << "#{name} #{order.id}"
        def self.respond_to_missing?(*) = true
      end

      # The old Order: its Xero and paid! methods from the old file.
      class Order
        ALL = []
        attr_accessor :id, :xero_id, :needs_xero_update, :amount, :created_at, :updated_at, :paid_on, :payment_method
        def self.find(id) = ALL.find { _1.id == id }
        def self.find_by_xero_id(xid) = ALL.find { _1.xero_id == xid }
        def update_attribute(name, value) = send("#{name}=", value)
        def old_subscription = nil
        def needs_donation_receipt? = true
        def has_extra_products? = true
        def reader = Struct.new(:get_contact_id, :nzffa_membership_id).new("c-1", 1234)
        def subscription = Struct.new(:expires_on).new(Date.new(2026, 12, 31))
        def add_order_lines_to_invoice(invoice) = invoice.line_items << :line
        source = File.read(File.join(LEGACY, "order.rb"))
        %w[paid! advance_payment? create_xero_invoice update_xero_invoice].each do |name|
          class_eval(source[/^  def #{Regexp.escape(name)}.*?^  end\n/m])
        end
      end
      # Rails 2.3 named scopes, as conditions on these rows.
      class << Order
        def not_synced_to_xero = Scope.new(Order::ALL.select { _1.xero_id.nil? || _1.needs_xero_update == true })
      end
      class Scope
        def initialize(rows) = @rows = rows
        def with_not_zero_amount = Scope.new(@rows.select { !_1.amount.nil? && (_1.amount > 0 || _1.amount < 0) })
        def all(conditions:)
          raise "unknown" unless conditions[0] == "created_at >= ?"
          @rows.select { _1.created_at >= conditions[1] }
        end
      end
      class ActiveRecord; class Base; end; end
      module Admin; class ResourceController
        attr_accessor :flash, :out, :params
        def redirect_to(target) = (@out["redirect"] = target)
        def pluralize(n, word) = "#{n} #{n == 1 ? word : word + 's'}"
      end; end
      module Admin; module Xero; end; end
      class ApplicationController
        attr_accessor :flash, :out, :params
        def self.only_allow_access_to(*) = nil
        def redirect_to(target) = (@out["redirect"] = target)
      end
      module ActionView; module Helpers; module TextHelper; end; end; end

      # XeroSync and XeroOrderSync without the database.
      class XeroSyncBase
        def self.has_many(*) = nil
        def self.default_scope(*) = nil
        def self.after_create(*) = nil
        def self.named_scope(*) = nil
        def self.belongs_to(*) = nil
        def update_attribute(name, value) = (@completed_at = value)
      end
      out = {}
      data = input
      XeroConnection.client = Fake.new(data)

      # The orders sync page.
      Order::ALL.replace(data["orders"].map do |id, xid, flag, amount, created, _|
        o = Order.new
        o.id, o.xero_id, o.needs_xero_update, o.amount = id, xid, flag, amount
        o.created_at = o.updated_at = Time.parse("#{created}T09:00:00Z")
        o
      end)
      load File.join(legacy, "xero/orders_controller.rb")
      c = Admin::Xero::OrdersController.new
      c.flash, c.out = {}, {}
      c.index
      out["unsynced"] = c.instance_variable_get(:@unsynced_orders).map(&:id)
      c.sync
      out["flash"] = c.flash
      out["after"] = Order::ALL.map { [_1.id, _1.xero_id, _1.needs_xero_update] }
      out["sync_log"] = LOG.dup
      LOG.clear

      # The payment sync.
      Order::ALL.replace(data["invoices"].map do |xid, (id, paid_on, method, _)|
        o = Order.new
        o.id, o.xero_id, o.paid_on, o.payment_method = id, xid, paid_on && Date.parse(paid_on), method
        o
      end)
      source = File.read(File.join(legacy, "xero/xero_sync.rb")).sub("< ActiveRecord::Base", "< XeroSyncBase")
      eval(source.sub("sleep(2.seconds)", "nil"))
      eval(File.read(File.join(legacy, "xero/xero_order_sync.rb")).sub("< ActiveRecord::Base", "< XeroSyncBase"))
      last = data["last_sync"]
      XeroSync.define_singleton_method(:completed) { [Struct.new(:created_at).new(last && Time.parse(last))] }
      matched = []
      sync = XeroSync.new
      syncs = Object.new
      syncs.define_singleton_method(:create) do |order:, xero_payment_id:, xero_invoice_id:|
        matched << [order.id, xero_payment_id, xero_invoice_id]
        s = XeroOrderSync.new
        s.define_singleton_method(:order) { order }
        s.define_singleton_method(:xero_invoice_id) { xero_invoice_id }
        s.define_singleton_method(:xero_payment_id) { xero_payment_id }
        s.update_order
      end
      sync.define_singleton_method(:xero_order_syncs) { syncs }
      sync.sync_orders
      out["matched"] = matched
      out["paid"] = Order::ALL.map { [_1.id, _1.payment_method, _1.paid_on&.iso8601] }
      out["payment_log"] = LOG.dup
      LOG.clear

      # The reader's contact.
      reader = Struct.new(:xero_id, *data["reader"].keys.map(&:to_sym)).new(nil, *data["reader"].values)
      reader.define_singleton_method(:update_attribute) { |_, v| self.xero_id = v }
      reader.singleton_class.class_eval(File.read(File.join(legacy, "reader_mixin.rb"))[/^  def get_contact_id.*?^  end\n/m])
      out["contact"] = reader.get_contact_id
      out["contact_log"] = LOG.dup

      # The status page.
      load File.join(legacy, "xero/xero_controller.rb")
      out["status"] = [[true, nil], [false, true], [false, false]].map do |active, refreshes|
        XeroConnection.active, XeroConnection.refreshes = active, refreshes
        x = Admin::XeroController.new
        x.flash, x.out = Hash.new { |h, k| h[k] = {} }, {}
        def x.flash = (@f ||= Struct.new(:now).new({}))
        x.index
        [x.flash.now[:error], x.instance_variable_get(:@auth_url)]
      end
      puts JSON.generate(out)
    RUBY
  end

  def run_old(contacts: [], last_sync: LAST_SYNC)
    data = { "orders" => ORDERS.map { _1.first(5) }, "fail" => ORDERS.select { _1[5] == :fail }.flat_map { [_1[0], _1[1]].compact },
             "payments" => PAYMENTS, "invoices" => INVOICES, "contacts" => contacts, "reader" => READER, "last_sync" => last_sync }
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", old_script, OLD, JSON.generate(data))
    assert status.success?, stderr
    JSON.parse(stdout)
  end

  def old = @old ||= run_old

  def orders
    ORDERS.map do |id, xid, flag, amount, created, _|
      S::Order.new(id:, xero_id: xid, needs_xero_update: flag, amount:, created_at: Time.parse("#{created}T09:00:00Z"))
    end
  end

  def test_the_orders_to_send
    assert_equal old["unsynced"], S.unsynced(orders, since: Date.new(2020, 1, 1)).map(&:id)
    assert_equal [1, 4, 5, 8, 9, 10, 11, 12], old["unsynced"]
    assert_equal [1, 4, 5, 6, 8, 9, 10, 11, 12], S.unsynced(orders).map(&:id), "with no setting, every order"
  end

  def test_sending_orders
    sent = S.unsynced(orders, since: Date.new(2020, 1, 1))
    ok = ORDERS.to_h { [_1[0], _1[5] == :ok] }
    after = orders.to_h do |o|
      next [o.id, [o.xero_id, o.needs_xero_update]] unless sent.include?(o)
      xero_id = S.action(o) == :create && ok[o.id] ? "inv-#{o.id}" : o.xero_id
      [o.id, [xero_id, S.needs_xero_update_after(o, succeeded: ok[o.id])]]
    end
    expected = old["after"].to_h { |id, xid, flag| [id, [xid, flag]] }
    # As decided: sending an order clears its flag, which the old code left set.
    assert_equal [true, true], [expected[4][1], expected[11][1]]
    expected[4] = ["inv-4", false]
    expected[11] = ["inv-11", false]
    assert_equal expected, after
    assert_equal %w[created\ 1 updated\ inv-4 created\ 9 created\ 10 created\ 11], old["sync_log"]
    assert_equal %i[create update update create create create create create], sent.map { S.action(_1) }

    still = S.unsynced(orders.map { |o| S::Order.new(id: o.id, xero_id: after[o.id][0], needs_xero_update: after[o.id][1], amount: o.amount, created_at: o.created_at) },
                       since: Date.new(2020, 1, 1))
    assert_equal [5, 8, 12], still.map(&:id)
    # The old page still counted orders 4 and 11 as failed.
    assert_equal({ "error" => "5 orders failed to sync to Xero" }, old["flash"])
    assert_equal [:error, "3 orders failed to sync to Xero"], S.sync_message(sent: sent.size, still_unsynced: still.size)
    assert_equal [:error, "1 order failed to sync to Xero"], S.sync_message(sent: 4, still_unsynced: 1)
    assert_equal [:notice, "Synced 4 orders to Xero."], S.sync_message(sent: 4, still_unsynced: 0)
  end

  def test_the_payment_sync
    since = S.payments_since(Time.parse(LAST_SYNC), now: NOW)
    assert_equal Time.parse(LAST_SYNC), since
    assert_equal NOW - (7 * 24 * 60 * 60), S.payments_since(nil, now: NOW), "a week back the first time"
    payments = PAYMENTS.select { Time.parse("#{_1[3]}T00:00:00Z") >= since }
                       .map { |id, inv, account, _| S::Payment.new(payment_id: id, invoice_id: inv, account_code: account) }
    by_xero_id = INVOICES.to_h { |xid, (id, paid_on, _, _)| [xid, S::Order.new(id:, xero_id: xid, paid_on: paid_on && Date.parse(paid_on))] }
    fully = ->(xid) { INVOICES[xid]&.at(3)&.then { Date.parse(_1) } }
    methods = RadiantMembershipManager::Xero::PaymentMethods.new(by_account_code: { "1-1000" => "Direct Debit", "1-1180" => "Cheque" })
    matches = S.matches(payments, orders_by_xero_id: by_xero_id, fully_paid_on: fully, methods:)

    assert_equal old["matched"], matches.map { [_1.order_id, _1.payment_id, _1.invoice_id] }
    paid = old["paid"].to_h { |id, method, on| [id, [method, on]] }
    # The old sync paid order 22 again, though it was paid online, and
    # sent its emails again.
    assert_equal ["Cheque", "2026-06-12"], paid[22]
    assert_includes old["payment_log"], "deliver_donation_receipt_to_member 22"
    paid[22] = nil
    ported = matches.to_h { [_1.order_id, _1.pay&.then { |m, on| [m, on.iso8601] }] }
    assert_equal paid.reject { |id, _| id == 21 }.compact, ported.compact
    assert_equal [nil, nil], [ported[21], paid[21]&.first], "not fully paid: not marked paid"
  end

  def reader = S::Reader.new(**READER.transform_keys(&:to_sym).slice(*S::Reader.members))

  def test_finding_the_reader_s_contact
    same = { "name" => "Pat Brown", "id" => "c-same" }
    # The old code took the first contact with the name.
    assert_equal "c-same", run_old(contacts: [same])["contact"]
    assert_nil S.matching_contact([XeroRuby::Accounting::Contact.new(contact_id: "c-same", name: "Pat Brown", email_address: "other@example.nz")], reader),
               "as decided, a contact with another email isn't used"
    match = XeroRuby::Accounting::Contact.new(contact_id: "c-pat", name: " pat brown", email_address: "PAT@example.nz ")
    assert_equal "c-pat", S.matching_contact([XeroRuby::Accounting::Contact.new(contact_id: "x", name: "Pat Brown"), match], reader).contact_id
    assert_nil S.matching_contact([match], reader.with(email: nil)), "no email: a new contact"
    assert_nil S.matching_contact([XeroRuby::Accounting::Contact.new(contact_id: "x", name: "Pat Brown")], reader.with(email: " ")),
               "no email on either: still a new contact"
    assert_equal "Pat \"PB\" Brown", S.contact_search(reader.with(name: "Pat \"PB\" Brown")), "a quote is just a search term"
  end

  def test_a_new_contact_has_the_old_details
    assert_equal "new-contact", old["contact"]
    sent = JSON.parse(old["contact_log"].first.delete_prefix("contact "))
    contact = S.new_contact(reader)
    assert_equal [sent["name"], sent["email_address"]], [contact.name, contact.email_address]
    assert_equal [sent["phones"].first["number"], "DEFAULT"], [contact.phones.first.phone_number, contact.phones.first.phone_type]
    address = sent["addresses"].first
    assert_equal address.values_at("type", "line1", "line2", "city", "region", "country", "postal_code"),
                 contact.addresses.first.then { [_1.address_type, _1.address_line1, _1.address_line2, _1.city, _1.region, _1.country, _1.postal_code] }
  end

  def test_the_status_page
    assert_equal [[nil, nil], [nil, nil], [S::NO_CONNECTION, "https://login.xero.com/authorize"]], old["status"]
    assert_equal [true, nil, nil], S.status(active: true, auth_url: "x").to_h.values
    assert_equal [false, S::NO_CONNECTION, "https://login.xero.com/authorize"],
                 S.status(active: false, auth_url: "https://login.xero.com/authorize").to_h.values
    assert S.active?(NOW.to_i + 1, now: NOW)
    refute S.active?(NOW.to_i, now: NOW)
    refute S.active?(nil, now: NOW)
  end

  def test_the_invoices_since_setting
    org = ->(v) { RadiantMembershipManager::Organisation.errors({ "membership.xero.invoices_since" => v }).to_h["membership.xero.invoices_since"] }
    assert_nil org.("2020-01-01")
    assert_nil org.("")
    assert_equal "must be a date as year-month-day, such as 2020-01-01", org.("2020-02-30")
    assert_equal "must be a date as year-month-day, such as 2020-01-01", org.("1/1/2020")
  end

  def test_the_payment_methods_setting
    org = ->(v) { RadiantMembershipManager::Organisation.errors({ "membership.xero.payment_methods" => v }).to_h["membership.xero.payment_methods"] }
    assert_nil org.("1-1000 = Direct Debit\n\n 1-1180=Cheque \n")
    assert_nil org.("")
    assert_match(/\Amust be one Xero account code and payment method per line/, org.("1-1000 = Paypal"))
    assert_match(/\Amust be one Xero account code/, org.("= Cheque"))
    assert_match(/\Amust be one Xero account code/, org.("1-1000 Cheque"))

    methods = RadiantMembershipManager::Organisation.new("membership.xero.payment_methods" => "1-1000 = Direct Debit\n1-1180 = Cheque").xero_payment_methods
    assert_equal ["Direct Debit", "Cheque", "Credit Card"], %w[1-1000 1-1180 4-0100].map { methods.for_account(_1) }
    assert_equal "Credit Card", RadiantMembershipManager::Organisation.new({}).xero_payment_methods.for_account("1-1000")
  end
end
