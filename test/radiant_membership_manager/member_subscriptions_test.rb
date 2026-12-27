require "test_helper"
require "json"
require "open3"
require "rbconfig"

# Runs NZFFA's SubscriptionsController (test/legacy/nzffa) with its real
# Subscription lookups and ReaderMixin, over the same subscriptions as the
# port, and compares what each page does.
class MemberSubscriptionsTest < Minitest::Test
  OLD = File.expand_path("../legacy/nzffa", __dir__)
  M = RadiantMembershipManager::MemberSubscriptions
  TODAY = Date.new(2026, 6, 15)

  # A reader's subscriptions: id, begins, expires, cancelled, paid on
  # (nil: unpaid), xero id.
  SETS = {
    "none" => [],
    "current" => [[11, "2026-01-01", "2026-12-31", nil, "2026-01-10", nil]],
    "abandoned" => [[21, "2025-01-01", "2025-12-31", nil, "2025-01-05", nil], [22, "2026-03-01", "2026-12-31", nil, nil, "X22"]],
    "expired" => [[31, "2025-01-01", "2025-12-31", nil, "2025-01-05", nil]],
    "cancelled" => [[41, "2025-01-01", "2025-12-31", nil, "2025-01-05", nil], [42, "2026-02-01", "2026-12-31", "2026-02-02", nil, nil]],
    "renewal_abandoned" => [[51, "2026-01-01", "2026-12-31", nil, "2026-01-02", nil], [52, "2027-01-01", "2027-12-31", nil, nil, nil]],
    "placeholder" => [[61, "2026-01-01", "2026-12-31", nil, "2000-01-01", nil]],
    "future_only" => [[71, "2027-01-01", "2027-12-31", nil, "2026-06-01", nil]],
    "first_paid_day" => [[81, "2026-01-01", "2026-12-31", nil, "2001-01-01", nil]],
    "ends_today" => [[82, "2026-01-01", "2026-06-15", nil, "2026-01-02", nil]]
  }.freeze
  # Another reader's subscription, which no page should touch.
  OTHER = [91, "2026-01-01", "2026-12-31", nil, "2026-01-01", nil].freeze

  # The pages each set is put through: action, params.
  ACTIONS = [
    ["index", {}], ["cancel", {}], ["modify", {}], ["renew", {}], ["print_renewal", {}], ["new", {}],
    ["print", {}], ["print_own", {}], ["print_other", {}],
    ["create", { "commit" => "Pay" }], ["create", { "commit" => "Print and pay by direct credit" }],
    ["create", { "commit" => "Pay", "invalid" => true }], ["create", { "commit" => "Pay", "next_year" => true }],
    ["upgrade", { "commit" => "Pay" }], ["upgrade", { "commit" => "Print and pay by direct credit" }],
    ["upgrade", { "commit" => "Pay", "invalid" => true }], ["quote_new", {}], ["quote_upgrade", {}], ["quote_new", { "next_year" => true }]
  ].freeze

  def old
    script = <<~'RUBY'
      require "json"; require "date"
      legacy, input = ARGV[0], JSON.parse(ARGV[1])
      TODAY = Date.new(2026, 6, 15)
      class Date; def self.today = TODAY; end
      class Object; def blank? = respond_to?(:empty?) ? empty? : !self; def present? = !blank?; def try(m) = send(m); end
      class NilClass; def blank? = true; def try(*) = nil; end
      class String; def blank? = self !~ /\S/; end
      module NzffaSettings; def self.method_missing(*) = 0; def self.forest_size_levys = {}; end
      module CalculatesSubscriptionLevy
        def self.credit_if_upgraded(sub) = 30.0
        def self.upgrade_price(current, new_sub) = 70.0
      end
      # Evaluates the old queries' SQL conditions on the stand-in rows.
      module Sql
        def self.value(token, binds, named)
          case token
          when "?" then binds.shift
          when /\A:(\w+)\z/ then named[$1.to_sym]
          when /\A["'](.*)["']\z/ then Date.parse($1)
          end
        end
        def self.column(r, name)
          case name
          when "orders.paid_on" then r.order&.paid_on
          when "reader_id", "begins_on", "expires_on", "cancelled_on" then r.send(name)
          else raise "unknown column #{name}"
          end
        end
        def self.match?(r, conditions)
          return true if conditions.nil?
          text, *rest = conditions.is_a?(Array) ? conditions : [conditions]
          named = rest.first.is_a?(Hash) ? rest.first : {}
          binds = rest.first.is_a?(Hash) ? [] : rest.dup
          text.split(/\s+and\s+/i).map(&:strip).all? do |clause|
            if clause =~ /\A(\S+)\s+is\s+null\z/i
              column(r, $1).nil?
            elsif clause =~ /\A(\S+)\s*(<=|>=|<|>|=)\s*(\S+)\z/
              left, op, right = column(r, $1), $2, value($3, binds, named)
              !left.nil? && !right.nil? && left.send(op == "=" ? :== : op, right)
            else
              raise "unknown clause #{clause}"
            end
          end
        end
      end
      class Proxy
        def initialize(scopes) = @scopes = scopes
        def find_by_reader_id(id, options = {})
          rows = Subscription::ALL.select { |r| r.reader_id == id && @scopes.all? { Sql.match?(r, _1) } && Sql.match?(r, options[:conditions]) }
          raise "unknown order" unless options[:order] == "id desc"
          rows.max_by(&:id)
        end
        def find(all, options) = Subscription::ALL.select { |r| @scopes.all? { Sql.match?(r, _1) } && Sql.match?(r, options[:conditions]) }
      end
      module ActiveRecord; class RecordNotFound < StandardError; end; class Base
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        def self.named_scope(name, body)
          define_singleton_method(name) { Proxy.new([(body.respond_to?(:call) ? body.call : body)[:conditions]]) }
        end
        def self.find_by_reader_id(id, options = {}) = Proxy.new([]).find_by_reader_id(id, options)
      end; end
      Order = Struct.new(:id, :paid_on, :xero_id, :lines, :amount, :log) do
        def paid? = !paid_on.nil?
        def present? = true
        def order_lines = self
        def build(attrs) = lines << attrs
        def order_lines=(other)
          self.lines = other.lines.dup
          log << "lines replaced"
        end
        def add_extra_products_from_params_hash(products) = (log << "products #{products.to_a.inspect}")
        def calculate_amount = [lines.sum { _1[:amount].to_f }, 0].max
        def save = (log << "order saved")
        def update_attribute(k, v) = (log << "order #{k}=#{v}")
        def update_xero_invoice = (log << "xero updated")
        def subscription = $saved_sub
        def extra_product_order_lines = []
      end
      class Subscription < ActiveRecord::Base
        FIELDS = %i[id reader_id begins_on expires_on cancelled_on order membership_type main_branch contribute_to_research_fund
                    research_fund_contribution_amount research_fund_contribution_is_donation tree_grower_delivery_location
                    ha_of_planted_trees receive_tree_grower_magazine special_interest_groups belongs_to_fft nz_tree_grower_copies
                    invalid choice]
        attr_accessor(*FIELDS)
        attr_writer :groups
        def self.new(attrs = {})
          sub = allocate
          attrs.each { |k, v| sub.send("#{k}=", v) }
          sub.after_initialize
          yield sub if block_given?
          sub
        end
        def [](key) = instance_variable_get("@#{key}")
        def groups = (@groups ||= [])
        def group_subscriptions = Struct.new(:s) { def clear = ($log << "groups cleared #{s.id}") }.new(self)
        def update_attributes(attrs) = (attrs.each { |k, v| send("#{k}=", v) }; $log << "updated #{id}"; true)
        def update_attribute(k, v) = (send("#{k}=", v); $log << "#{k} set on #{id}")
        def valid? = !invalid
        def contribute_to_research_fund? = contribute_to_research_fund
        def receive_tree_grower_magazine? = receive_tree_grower_magazine
        def research_fund_contribution_is_donation? = research_fund_contribution_is_donation
        attr_writer :reader
        def reader = @reader || $reader
      end
      load File.join(legacy, "subscription.rb")
      class Subscription
        attr_accessor :belongs_to_fft
      end
      class Group
        def self.branches = Kind.new
        def self.action_groups = Kind.new
        class Kind < Array; def find(ids) = []; end
      end
      class Reader
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        def self.find_by_id(id) = id.to_i == 9 ? $other : $reader
        attr_accessor :id
        def subscriptions
          mine = Subscription::ALL.select { _1.reader_id == id }
          builder = Object.new
          builder.define_singleton_method(:find) { |sid| mine.find { _1.id == sid.to_i } || raise(ActiveRecord::RecordNotFound) }
          builder.define_singleton_method(:new) { |attrs| Subscription.new((attrs || {}).merge("reader_id" => 1)).tap { |s| s.id = 999; $saved_sub = s } }
          builder
        end
      end
      load File.join(legacy, "reader_mixin.rb")
      Reader.include(ReaderMixin)
      module CreateOrder
        def self.from_subscription(sub) = Order.new(500, nil, nil, [{ kind: "levy", amount: 100.0 }], 100.0, $log).tap { $saved_sub = sub; $order = _1 }
        def self.upgrade_subscription(from:, to:) = Order.new(501, nil, nil, [{ kind: "levy", amount: 100.0 }, { kind: "refund", amount: -30.0 }], 100.0, $log).tap { $saved_sub = to; $order = _1 }
      end
      # Rails' parameters, read by string or symbol.
      class Params < Hash
        def self.of(hash) = hash.each_with_object(new) { |(k, v), h| h[k] = v.is_a?(Hash) ? of(v) : v }
        def [](key) = super(key.to_s)
        def []=(key, value)
          super(key.to_s, value)
        end
      end
      class ReaderActionController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
      end
      module ActionView; module Helpers; module NumberHelper
        def number_to_currency(n) = "$" + format("%.2f", n).reverse.scan(/\d{1,3}(?:\.\d+)?|\D+/).join.reverse.then { |s| s.sub(/(\d)(?=(\d{3})+\.)/) { "#{$1}," } }
        def number_with_precision(n, precision:) = format("%.#{precision}f", n)
      end; end; end
      load File.join(legacy, "subscriptions_controller.rb")
      class SubscriptionsController
        attr_accessor :params, :result
        def flash = (@flash ||= {})
        def current_reader = $reader
        def current_reader=(_reader); end
        def require_reader = nil
        def redirect_to(*args) = (@result ||= ["redirect", args.first.is_a?(Hash) ? args.first[:action].to_s : args.first.to_s])
        def render(*args)
          @json = args.first[:json] if args.first.is_a?(Hash)
          @result ||= ["render", args.first.is_a?(Hash) ? args.first.keys.first.to_s : args.first.to_s]
        end
        def subscriptions_path = "index"
        def upgrade_subscriptions_path = "upgrade"
        def print_subscriptions_path(opts) = "print:#{opts[:params][:id]}"
        def make_payment_order_path(order) = "payment:#{order.id}"
      end
      out = input["cases"].map do |set, action, params|
        $log = []
        $order = nil
        Subscription.const_set(:ALL, []) unless Subscription.const_defined?(:ALL, false)
        Subscription::ALL.clear
        (input["sets"][set] + [input["other"]]).each do |sid, b, e, c, paid, xero|
          sub = Subscription.new(id: sid, reader_id: sid == 91 ? 9 : 1, begins_on: Date.parse(b), expires_on: Date.parse(e),
                                 cancelled_on: c && Date.parse(c), contribute_to_research_fund: true, choice: "c#{sid}")
          sub.order = Order.new(sid * 10, paid && Date.parse(paid), xero, [], 0, $log)
          Subscription::ALL << sub
        end
        $reader = Reader.new.tap { _1.id = 1 }
        $other = Reader.new.tap { _1.id = 9 }
        ctl = SubscriptionsController.new
        sub_params = { "branches" => [""], "action_groups" => [], "invalid" => params["invalid"], "reader_id" => 1,
                       "begins_on" => params["next_year"] ? Date.new(2027, 1, 1) : TODAY, "expires_on" => params["next_year"] ? Date.new(2027, 12, 31) : Date.new(2026, 12, 31) }
        ctl.params = Params.of(commit: params["commit"], subscription: sub_params, products: { "3_amount" => "1" })
        name = action
        case action
        when "print_own" then ctl.params[:id] = input["sets"][set].first&.first; name = "print"
        when "print_other" then ctl.params[:id] = 91; name = "print"
        end
        ctl.params[:id] = nil if action == "print"
        error = nil
        begin
          ctl.send(name)
          ctl.result ||= ["render", name] # Rails renders the action's own view
        rescue ActiveRecord::RecordNotFound
          error = "not found"
        rescue StandardError => e
          error = "#{e.class}: #{e.message[0, 80]}"
        end
        shown = ctl.instance_variable_get(:@subscription)
        shown = shown && { "id" => shown.id, "begins_on" => shown.begins_on.to_s, "expires_on" => shown.expires_on.to_s,
                           "contribution" => shown.contribute_to_research_fund, "choice" => shown.choice }
        cancelled = Subscription::ALL.select { _1.cancelled_on == TODAY }.map(&:id)
        lines = $order&.lines&.map { _1[:particular] || _1[:kind] }
        { "result" => ctl.result, "flash" => ctl.flash[:error], "error" => error, "shown" => shown, "cancelled" => cancelled, "log" => $log,
          "lines" => lines, "json" => ctl.instance_variable_get(:@json) }
      end
      puts JSON.generate(out)
    RUBY
    cases = SETS.keys.product(ACTIONS).map { |set, (action, params)| [set, action, params] }
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, JSON.generate(cases:, sets: SETS, other: OTHER))
    assert status.success?, err
    [cases, JSON.parse(out)]
  end

  def subs(set)
    SETS.fetch(set).map do |id, b, e, c, paid, xero|
      M::Subscription.new(id:, begins_on: Date.parse(b), expires_on: Date.parse(e), cancelled_on: c && Date.parse(c),
                          paid_on: paid && Date.parse(paid), order_id: id * 10, accounts_id: xero, choices: { choice: "c#{id}", contribution: 5 })
    end
  end

  def draft(*amounts) = RadiantMembershipManager::OrderDraft.new(amounts.map { line(_1) })
  def line(amount) = RadiantMembershipManager::Line.new(kind: :level, key: "l#{amount}", description: "x", unit_amount: BigDecimal(amount.to_s), account_codes: { current: "200" })
  def surcharge = RadiantMembershipManager::Surcharge.new(rate: "0.023", account_code: "260")

  def form(params)
    next_year = params["next_year"]
    M::Form.new(begins_on: next_year ? Date.new(2027, 1, 1) : TODAY, expires_on: next_year ? Date.new(2027, 12, 31) : Date.new(2026, 12, 31))
  end

  # The port's outcome for a case, in the old run's terms.
  def run_port(set, action, params)
    s = subs(set)
    errors = params["invalid"] ? [[:base, "invalid"]] : []
    o = case action
        when "index" then return { page: M.page(s, on: TODAY) }
        when "cancel" then M.cancel(s, on: TODAY)
        when "modify" then M.modify(s, on: TODAY)
        when "renew" then M.renew(s, on: TODAY)
        when "print_renewal" then M.print_renewal(s, on: TODAY)
        when "new" then M.new_form(s, on: TODAY)
        when "print" then M.print(s)
        when "print_own" then M.print(s, id: s.first&.id)
        when "print_other" then M.print(s, id: 91)
        when "create" then M.create(s, form(params), draft: draft(100), errors:, commit: params["commit"], surcharge:)
        when "upgrade" then M.upgrade(s, form(params), upgrade: draft(100, -30), errors:, commit: params["commit"], surcharge:, on: TODAY)
        when "quote_new" then return { json: M.quote(draft(100), form(params), surcharge:) }
        when "quote_upgrade" then return { json: M.quote_upgrade(draft(100), draft(100, -30), form(params), surcharge:) }
        end
    o
  end

  def results = @@results ||= old

  # How the old result reads in the port's terms.
  def old_outcome(o)
    return :not_found if o["error"] == "not found"

    kind, where = o["result"] || [nil, nil]
    { kind:, where:, flash: o["flash"], error: o["error"], cancelled: o["cancelled"] }
  end

  def port_outcome(o, s)
    return :not_found if o == :not_found

    where = if o.redirect == :index then "index"
            elsif o.redirect == :payment then "payment:#{o.order.order_id || (o.order.replaces ? 501 : 500)}"
            elsif o.redirect == :print then "print:#{o.order.subscription_id || 999}"
            elsif o.render == :print && o.form then "print"
            else o.render.to_s
            end
    kind = o.redirect ? "redirect" : "render"
    { kind:, where:, flash: o.error, error: nil, cancelled: o.cancel ? [o.cancel.first] : [] }
  end

  # The form shown, and what a purchase saves, against the old page.
  def check_details(set, action, params, old, o)
    return if o == :not_found
    label = "#{set} #{action} #{params}"
    shown = old["shown"]
    if o.form && shown && %w[modify renew new print_renewal].include?(action)
      assert_equal [shown["begins_on"], shown["expires_on"]], [o.form.begins_on.to_s, o.form.expires_on.to_s], label
      if %w[modify renew].include?(action)
        assert_nil o.form.choices[:contribution], label
        refute shown["contribution"], label
      elsif action == "print_renewal"
        assert_equal 5, o.form.choices[:contribution], label
        assert shown["contribution"], label
      end
      # A new form is a fresh subscription (999 in the old run) or the abandoned one.
      same(shown["id"] == 999 ? nil : shown["id"], o.form.reuses, label) if action == "new"
    end
    assert_equal shown["id"], o.subscription.id, label if o.subscription
    return unless o.order

    assert_equal old["log"].include?("updated #{o.order.subscription_id}"), !o.order.subscription_id.nil?, label
    assert_equal old["log"].include?("xero updated"), o.order.update_accounts, label
    assert_equal old["lines"].include?("Credit Card Surcharge"), o.order.lines.any? { _1.kind == :surcharge }, label
    same((action == "upgrade" ? subs(set).find { _1.active_on?(TODAY) }&.id : nil), o.order.replaces, label)
  end

  def same(expected, actual, label) = expected.nil? ? assert_nil(actual, label) : assert_equal(expected, actual, label)

  # Cases where the port differs, by fix: set, action → what the old
  # page did instead.
  def fixed?(set, action, old)
    case action
    when "cancel" then %w[abandoned renewal_abandoned].include?(set) # Fix: cancels the unpaid one
    when "print_renewal" then set == "none" # Fix: says so instead of failing
    when "upgrade" then !old["error"].nil? # Fix: says so instead of failing
    when "index" then true # checked below
    else false
    end
  end

  def test_pages_match_the_old_controller
    cases, out = results
    compared = 0
    cases.each_with_index do |(set, action, params), i|
      old = out[i]
      next if fixed?(set, action, old)

      port = run_port(set, action, params)
      got = port.is_a?(Hash) ? port : port_outcome(port, subs(set))
      want = old_outcome(old)
      want[:where] = "print" if want.is_a?(Hash) && want[:where] == "print" # renders print
      if want.is_a?(Hash) && action == "create" && want[:where].start_with?("payment") && got.is_a?(Hash)
        # The old page built a new order (500) or reused the abandoned one.
      end
      if action.start_with?("quote")
        assert_equal old["json"].transform_keys(&:to_sym), got[:json], "#{set} #{action}"
        compared += 1
        next
      end
      assert_equal want, got, "#{set} #{action} #{params}: old #{old.inspect}"
      check_details(set, action, params, old, run_port(set, action, params))
      compared += 1
    end
    assert_equal 156, compared
  end

  def old_case(set, action, params = {})
    cases, out = results
    out[cases.index([set, action, params])]
  end

  # The subscription page: what it shows, and the options it offers.
  PAGES = {
    "none" => [nil, [:buy], []], "current" => [11, %i[modify renew], [11]], "abandoned" => [22, %i[pay cancel], [21]],
    "expired" => [31, [:renew], [31]], "cancelled" => [41, [:renew], [41]],
    "renewal_abandoned" => [52, %i[pay cancel], [51]], "placeholder" => [61, [:renew], []], "future_only" => [71, [:renew], [71]],
    "first_paid_day" => [81, [:renew], []], "ends_today" => [82, %i[modify renew], [82]]
  }.freeze

  def test_the_page_shows_the_old_subscription_without_dead_ends
    PAGES.each do |set, (id, options, invoices)|
      page = M.page(subs(set), on: TODAY)
      same id, page[:subscription]&.id, set
      assert_equal options, page[:options], set
      assert_equal invoices, page[:invoices].map(&:id), set
      old = old_case(set, "index")["shown"]
      # Fix (cancel button): the old page showed the cancelled one, still
      # offering to pay for it or cancel it.
      same(set == "cancelled" ? 42 : id, old&.fetch("id"), set)
    end
  end

  def test_cancel_cancels_the_unpaid_subscription
    { "abandoned" => 22, "renewal_abandoned" => 52 }.each do |set, id|
      o = M.cancel(subs(set), on: TODAY)
      assert_equal [[id, TODAY], :index, nil], [o.cancel, o.redirect, o.error], set
      assert_empty old_case(set, "cancel")["cancelled"], "the old page cancelled nothing"
    end
    assert_equal "You cannot cancel a paid subscription.. only modify it", M.cancel(subs("current"), on: TODAY).error
  end

  def test_missing_subscriptions_say_so_instead_of_failing
    o = M.print_renewal([], on: TODAY)
    assert_equal [:index, "No previous subscription found"], [o.redirect, o.error]
    assert_equal ["redirect", "back"], old_case("none", "print_renewal")["result"]

    %w[none abandoned expired cancelled placeholder future_only first_paid_day].each do |set|
      o = M.upgrade(subs(set), form({}), upgrade: draft(100), errors: [], commit: "Pay", surcharge:, on: TODAY)
      assert_equal [:index, "No active subscription found", nil], [o.redirect, o.error, o.order], set
      assert_match(/NoMethodError/, old_case(set, "upgrade", { "commit" => "Pay" })["error"], set)
    end
  end

  def test_abandoned_retries_change_nothing_until_they_pass
    o = M.create(subs("renewal_abandoned"), form({}), draft: draft(100), errors: [], commit: "Pay", surcharge:)
    assert_equal [:index, "You already have an active subscription for this time", nil], [o.redirect, o.error, o.order]
    assert_equal ["groups cleared 52", "updated 52"], old_case("renewal_abandoned", "create", { "commit" => "Pay" })["log"]

    o = M.create(subs("abandoned"), form({}), draft: draft(100), errors: [[:base, "invalid"]], commit: "Pay", surcharge:)
    assert_equal [:new, nil, [[:base, "invalid"]]], [o.render, o.order, o.errors]
    assert_equal ["groups cleared 22", "updated 22"], old_case("abandoned", "create", { "commit" => "Pay", "invalid" => true })["log"]
  end

  def test_the_surcharge_is_on_what_the_member_pays
    # A $100 subscription and a $40 product: the old page charged $2.30.
    o = M.create(subs("none"), form({}), draft: draft(100, 40), errors: [], commit: "Pay", surcharge:)
    assert_equal BigDecimal("3.22"), o.order.lines.find { _1.kind == :surcharge }.amount
    assert_equal BigDecimal("143.22"), o.order.amount

    # A $200 upgrade with $150 credit: the old page charged $4.60.
    o = M.upgrade(subs("current"), form({}), upgrade: draft(200, -150), errors: [], commit: "Pay", surcharge:, on: TODAY)
    assert_equal BigDecimal("1.15"), o.order.lines.find { _1.kind == :surcharge }.amount
    assert_equal BigDecimal("51.15"), o.order.amount
    assert_equal 11, o.order.replaces

    # Paying by direct credit adds none.
    o = M.create(subs("none"), form({}), draft: draft(100, 40), errors: [], commit: M::BY_DIRECT_CREDIT, surcharge:)
    assert_equal [:print, BigDecimal("140")], [o.redirect, o.order.amount]
  end

  def test_the_quotes_match_what_is_charged
    q = M.quote_upgrade(draft(200), draft(200, -150), form({}), surcharge:)
    assert_equal({ price: "$200.00", credit_card_fee: "$1.15", credit: "$150.00", upgrade_price: "$50.00",
                   expires_on: "31 December 2026", begins_on: "15 June 2026" }, q)
    assert_equal "$3.22", M.quote(draft(100, 40), form({}), surcharge:)[:credit_card_fee]
  end

  # Fix (others' quotes): the old quote used whichever reader the request
  # named. The port's quote takes no reader: the engine gives it the
  # signed-in reader's own upgrade.
  def test_the_upgrade_quote_names_no_reader
    assert_equal %i[price upgrade form surcharge], M.method(:quote_upgrade).parameters.map(&:last)
    assert_includes File.read(File.join(OLD, "subscriptions_controller.rb")), "Reader.find_by_id(params[:subscription][:reader_id])"
  end

  def test_products_from_the_form
    catalogue = { 3 => :book, 4 => :hat }
    assert_equal({ book: 2 }, M.products_from_params({ "3_amount" => "2", "4_amount" => "0" }, catalogue))
    assert_equal({}, M.products_from_params(nil, catalogue))
  end

  def test_renewal_years
    assert_equal [Date.new(2027, 1, 1), Date.new(2027, 12, 31)], M.renewal(subs("current"), on: TODAY).then { [_1.begins_on, _1.expires_on] }
    assert_equal [Date.new(2026, 1, 1), Date.new(2026, 12, 31)], M.renewal(subs("expired"), on: TODAY).then { [_1.begins_on, _1.expires_on] }
    assert_nil M.renewal([], on: TODAY)
  end

  def test_errors
    f = M::Form.new(begins_on: TODAY, expires_on: TODAY, choices: { contribution: BigDecimal("-1") })
    assert_equal [[:contribution, "must be greater than or equal to 0"], [:base, "no"]], M.errors(f, refused: "no")
    assert_empty M.errors(M::Form.new(begins_on: TODAY, expires_on: TODAY, choices: { contribution: 0 }))
  end
end
