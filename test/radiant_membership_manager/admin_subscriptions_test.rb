require "test_helper"
require "json"
require "open3"
require "rbconfig"

# Runs NZFFA's Admin::SubscriptionsController (test/legacy/nzffa) with its
# real Subscription lookups and ReaderMixin, over the same subscriptions as
# the port, and compares what each page does.
class AdminSubscriptionsTest < Minitest::Test
  OLD = File.expand_path("../legacy/nzffa", __dir__)
  A = RadiantMembershipManager::AdminSubscriptions
  M = RadiantMembershipManager::MemberSubscriptions
  TODAY = Date.new(2026, 6, 15)
  DOMAIN = "nzffa.org.nz"

  # Readers: id, email, postcode, opted out of renewal emails, and their
  # subscriptions: id, begins, expires, cancelled, paid on (nil: unpaid).
  READERS = [
    [1, "101@nzffa.org.nz", "6011", false, [[11, "2026-01-01", "2026-12-31", nil, "2026-01-05"]]],
    [2, "two@example.org", "3110", true, [[21, "2026-01-01", "2026-12-31", nil, "2026-01-05"], [22, "2027-01-01", "2027-12-31", nil, "2026-05-01"]]],
    [3, "three@example.org", "3110", false, [[31, "2026-01-01", "2026-12-31", nil, "2026-01-05"]]],
    [4, "admin@nzffa.org.nz", "6011", false, [[41, "2026-01-01", "2026-12-31", nil, "2026-01-05"]]],
    [5, "105@nzffa.org.nz", nil, false, [[51, "2026-03-01", "2026-12-31", nil, "2026-03-02"]]],
    [6, "106@NZFFA.org.nz", "6011", false, [[61, "2025-01-01", "2025-12-31", nil, "2025-01-05"]]],
    [7, "107@nzffa.org.nz", "9016", false, [[71, "2025-01-01", "2025-12-31", nil, "2025-01-05"], [72, "2026-01-01", "2026-12-31", nil, "2026-01-05"]]],
    [8, "108@nzffa.org.nz", "9016", false, [[81, "2025-01-01", "2025-12-31", nil, nil], [82, "2026-01-01", "2026-12-31", nil, "2000-01-01"]]],
    [9, "nine@example.org", "9016", true, [[91, "2026-01-01", "2026-12-31", "2026-02-01", "2026-01-05"]]],
    [10, "110@nzffa.org.nz", "0610", false, [[101, "2026-01-01", "2026-12-31", nil, "2026-01-05"], [102, "2026-02-01", "2026-12-31", nil, "2026-02-05"]]],
    [11, "111@nzffa.org.nz", "  ", false, [[111, "2026-01-01", "2026-12-31", nil, "2026-01-05"]]],
    [12, "twelve@example.org", "0610", true, [[121, "2026-01-01", "2026-12-31", nil, "2026-01-05"], [122, "2027-01-01", "2027-12-31", nil, nil]]],
    [13, "113@nzffa.org.nz", "6011", false, [[131, "2026-01-01", "2026-06-15", nil, "2026-01-05"]]],
    [14, "114@nzffa.org.nz", "6011", false, [[141, "2025-07-01", "2025-12-31", nil, "2025-07-05"], [142, "2026-08-01", "2026-12-31", nil, "2026-07-01"]]],
    [15, "115@nzffa.org.nz", "6011", false, [[151, "2025-01-01", "2025-12-31", "2025-03-01", "2025-01-05"]]],
    [16, "116@nzffa.org.nz", "6011", false, [[161, "2025-01-01", "2025-12-31", nil, "2000-01-01"]]],
    # Paid for half of next year only, so not for next year.
    [17, "seventeen@example.org", "3110", true, [[171, "2026-01-01", "2026-12-31", nil, "2026-01-05"], [172, "2027-01-01", "2027-06-30", nil, "2026-05-01"]]],
    # A subscription numbered before the readers listed above it.
    [18, "118@nzffa.org.nz", "0610", false, [[3, "2026-01-01", "2026-12-31", nil, "2026-01-05"]]]
  ].freeze

  def old_script
    <<~'RUBY'
      require "json"; require "date"
      require "active_support"
      require "active_support/core_ext/integer/time"
      require "active_support/core_ext/date/calculations"
      require "active_support/core_ext/object/blank"
      require "active_support/core_ext/object/try"
      legacy, input = ARGV[0], JSON.parse(ARGV[1])
      TODAY = Date.new(2026, 6, 15)
      class Date; def self.today = TODAY; end
      class Time; def self.now = Time.new(2026, 6, 15, 12, 0, 0); end
      module NzffaSettings; def self.method_missing(*) = 0; def self.respond_to_missing?(*) = true; def self.forest_size_levys = {}; end
      # Evaluates the old queries' conditions on the stand-in rows.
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
          return conditions.all? { |k, v| r.send(k) == v } if conditions.is_a?(Hash)
          text, *rest = conditions.is_a?(Array) ? conditions : [conditions]
          if text == "(readers.email LIKE ?) OR (readers.disallow_renewal_mails = ?)"
            # MySQL's LIKE ignores case; the pattern starts with %.
            pattern, flag = rest
            reader = Reader.find_by_id(r.reader_id)
            return reader.email.to_s.downcase.end_with?(pattern.delete_prefix("%").downcase) || reader.disallow_renewal_mails == flag
          end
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
      # A chain of named scopes, as Rails 2.3's proxy: it chains further
      # scopes and otherwise acts as the array of rows.
      class Proxy
        def initialize(scopes) = @scopes = scopes
        def rows(extra = nil) = Subscription::ALL.select { |r| (@scopes + [extra]).all? { Sql.match?(r, _1) } }
        def find_by_reader_id(id, options = {})
          raise "unknown order" unless options[:order] == "id desc"
          rows(options[:conditions]).select { _1.reader_id == id }.max_by(&:id)
        end
        def find(_all, options) = rows(options[:conditions])
        def method_missing(name, *args, &block)
          return Proxy.new(@scopes + [Subscription::SCOPES.fetch(name).call(*args)]) if Subscription::SCOPES.key?(name)
          rows.send(name, *args, &block)
        end
        def respond_to_missing?(*) = true
      end
      module ActiveRecord; class RecordNotFound < StandardError; end; class RecordInvalid < StandardError; end; class Base
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        SCOPES = {}
        def self.named_scope(name, body)
          SCOPES[name] = ->(*args) { (body.respond_to?(:call) ? body.call(*args) : body)[:conditions] }
          define_singleton_method(name) { |*args| Proxy.new([SCOPES[name].call(*args)]) }
        end
        def self.find_by_reader_id(id, options = {}) = Proxy.new([]).find_by_reader_id(id, options)
      end; end
      Order = Struct.new(:id, :paid_on, :subscription, :log) do
        def paid? = !paid_on.nil?
        def add_extra_products_from_params_hash(products) = (log << "products #{products.to_a.inspect}")
        def calculate_amount = 70.0
        def amount=(_value); end
        def save = (log << "order #{id} saved")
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
          (attrs || {}).each { |k, v| sub.send("#{k}=", v) }
          yield sub if block_given?
          sub.after_initialize
          sub
        end
        def self.find(id) = ALL.find { _1.id == id.to_i } || raise(ActiveRecord::RecordNotFound)
        def self.find_by_id(id) = ALL.find { _1.id == id.to_i }
        def self.paginate(page:, order:)
          raise "unknown order" unless order == "id desc"
          ALL.sort_by { -_1.id }.each_slice(30).to_a[(page || 1).to_i - 1] || []
        end
        def [](key) = instance_variable_get("@#{key}")
        def groups = (@groups ||= [])
        def reader = Reader.find_by_id(reader_id)
        def reader=(reader)
          @reader_id = reader&.id
        end
        def update_attribute(k, v) = (send("#{k}=", v); $log << "#{k} set on #{id}")
        def valid? = !invalid
        def save! = (valid? ? ($log << "subscription saved"; true) : raise(ActiveRecord::RecordInvalid))
        def contribute_to_research_fund? = contribute_to_research_fund
        def receive_tree_grower_magazine? = receive_tree_grower_magazine
        def research_fund_contribution_is_donation? = research_fund_contribution_is_donation
      end
      load File.join(legacy, "subscription.rb")
      class Subscription
        attr_accessor :belongs_to_fft
        const_set(:ALL, [])
      end
      class Group; def self.method_missing(*) = []; def self.respond_to_missing?(*) = true; end
      class Reader
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
        ALL = []
        def self.find_by_id(id) = ALL.find { _1.id == id.to_i }
        def self.find(id) = find_by_id(id)
        attr_accessor :id, :email, :postcode, :disallow_renewal_mails
      end
      load File.join(legacy, "reader_mixin.rb")
      Reader.include(ReaderMixin)
      module CreateOrder
        def self.from_subscription(sub) = Order.new(500, nil, sub, $log)
        def self.upgrade_subscription(from:, to:) = ($log << "replaces #{from.id}"; Order.new(501, nil, to, $log))
      end
      module Admin; end
      class AdminController
        def self.method_missing(*) = nil
        def self.respond_to_missing?(*) = true
      end
      load File.join(legacy, "admin_subscriptions_controller.rb")
      class Admin::SubscriptionsController
        attr_accessor :params, :result
        def flash = (@flash ||= {})
        def redirect_to(*args) = (@result ||= ["redirect", args.first])
        def render(*args) = (@result ||= ["render", args.first.is_a?(Hash) ? args.first.keys.first.to_s : args.first.to_s])
        def method_missing(name, *args)
          return [name.to_s.delete_suffix("_path"), *args.map { _1.respond_to?(:id) ? _1.id : _1 }] if name.end_with?("_path")
          super
        end
        def respond_to_missing?(name, *) = name.end_with?("_path") || super
      end
      dated = ->(s) { s && { "id" => s.id, "begins_on" => s.begins_on.to_s, "expires_on" => s.expires_on.to_s,
                             "contribution" => s.contribute_to_research_fund, "paid" => s.paid?, "choice" => s.choice } }
      out = input["cases"].map do |action, params|
        $log = []
        Subscription::ALL.clear
        Reader::ALL.clear
        input["readers"].each do |rid, email, postcode, optout, subs|
          Reader::ALL << Reader.new.tap { |r| r.id, r.email, r.postcode, r.disallow_renewal_mails = rid, email, postcode, optout }
          subs.each do |sid, b, e, c, paid|
            sub = Subscription.new(id: sid, reader_id: rid, begins_on: Date.parse(b), expires_on: Date.parse(e),
                                   cancelled_on: c && Date.parse(c), contribute_to_research_fund: true, choice: "c#{sid}")
            sub.order = Order.new(sid * 10, paid && Date.parse(paid), sub, $log)
            Subscription::ALL << sub
          end
        end
        ctl = Admin::SubscriptionsController.new
        ctl.params = { subscription: params["invalid"] ? { "invalid" => true } : nil, products: { "3_amount" => "1" } }.merge(params.transform_keys(&:to_sym))
        ctl.instance_variable_set(:@reader, Reader.find_by_id(params["reader_id"])) if params["reader_id"]
        error = nil
        begin
          ctl.send(action)
        rescue ActiveRecord::RecordNotFound
          error = "not found"
        rescue StandardError => e
          error = e.class.to_s
        end
        ivar = ->(name) { ctl.instance_variable_get(name) }
        extra = case action
                when "index" then { "ids" => ivar[:@subscriptions].map(&:id) }
                when "batches_to_print", "print_batch"
                  { "batches" => ivar[:@subs_by_postcode]&.transform_values { |subs| subs.map(&:id) },
                    "printed" => ivar[:@unsaved_orders]&.map { dated[_1.subscription] } }
                else { "shown" => dated[ivar[:@subscription]] }
                end
        { "result" => ctl.result, "flash" => ctl.flash[:error], "error" => error, "log" => $log,
          "cancelled" => Subscription::ALL.select { _1.cancelled_on == TODAY }.map(&:id) }.merge(extra)
      end
      puts JSON.generate(out)
    RUBY
  end

  def old(cases)
    @@old ||= {}
    @@old[cases] ||= begin
      out, err, status = Open3.capture3(RbConfig.ruby, "-e", old_script, OLD, JSON.generate(cases:, readers: READERS))
      assert status.success?, err
      JSON.parse(out)
    end
  end

  def sub(id, b, e, c, paid)
    M::Subscription.new(id:, begins_on: Date.parse(b), expires_on: Date.parse(e), cancelled_on: c && Date.parse(c),
                        paid_on: paid && Date.parse(paid), order_id: id * 10, choices: { choice: "c#{id}", contribution: 5 })
  end

  def readers
    READERS.map do |id, email, postcode, optout, subs|
      A::BatchReader.new(id:, postcode:, email:, disallow_renewal_mails: optout, subscriptions: subs.map { sub(*_1) })
    end
  end

  def all_subs = readers.flat_map(&:subscriptions)
  def find(id) = all_subs.find { _1.id == id }
  def subs_of(reader_id) = readers.find { _1.id == reader_id }.subscriptions
  def placeholder = ->(email) { email.to_s.match?(/\d+@#{Regexp.escape(DOMAIN)}\z/i) }
  def draft(*amounts) = RadiantMembershipManager::OrderDraft.new(amounts.map { line(_1) })
  def line(amount) = RadiantMembershipManager::Line.new(kind: :level, key: "l#{amount}", description: "x", unit_amount: BigDecimal(amount.to_s), account_codes: { current: "200" })
  def form = M::Form.new(begins_on: TODAY, expires_on: Date.new(2026, 12, 31))

  def form_of(shown) = shown && [shown["begins_on"], shown["expires_on"], shown["contribution"] ? 5 : nil]
  def port_form(f) = [f.begins_on.to_s, f.expires_on.to_s, f.choices[:contribution]]

  def test_the_list_pages_through_newest_first
    subs = (1..65).map { sub(_1, "2026-01-01", "2026-12-31", nil, nil) }
    assert_equal [[65, 36, 3, 1], [35, 6, 3, 2], [5, 1, 3, 3]],
                 (1..3).map { |p| l = A.list(subs, page: p); [l[:subscriptions].first.id, l[:subscriptions].last.id, l[:pages], l[:page]] }
    assert_equal [[], 1], A.list([], page: 2).values_at(:subscriptions, :pages)
    out = old([["index", { "page" => 1 }]])
    assert_equal all_subs.map(&:id).sort.reverse, out[0]["ids"]
    assert_equal out[0]["ids"], A.list(all_subs)[:subscriptions].map(&:id)
  end

  # Each subscription through the pages that take one: the old page's
  # form and where it went, against the port's.
  def test_subscription_pages_match_the_old_controller
    ids = all_subs.map(&:id)
    cases = ids.flat_map { |id| %w[edit renew print print_renewal cancel].map { [_1, { "id" => id }] } }
    out = old(cases)
    cases.each_with_index do |(action, params), i|
      o, s = out[i], find(params["id"])
      label = "#{action} #{params}: #{o.inspect}"
      case action
      when "edit"
        got = A.edit(s, on: TODAY)
        if s.paid?
          assert_equal ["render", "subscriptions/modify"], o["result"], label
          assert_equal form_of(o["shown"]), port_form(got.form), label
          assert_equal :modify, got.render
        else
          # The message's typo ("beed") is fixed.
          assert_equal ["redirect", ["admin_subscription", s.id]], o["result"], label
          assert_equal o["flash"].sub("beed", "been"), got.error, label
          assert_equal [:show, s.id], [got.redirect, got.subscription.id], label
        end
      when "renew"
        assert_equal ["render", "subscriptions/new"], o["result"], label
        assert_equal form_of(o["shown"]), port_form(A.renew(s).form), label
      when "print"
        assert_equal [o["shown"]["id"], :print], [A.print(s).subscription.id, A.print(s).render], label
      when "print_renewal"
        assert_equal form_of(o["shown"]), port_form(A.print_renewal(s).form), label
        refute o["shown"]["paid"], "the old renewal is headed as a renewal"
      when "cancel"
        got = A.cancel(s, on: TODAY)
        assert_equal ["redirect", "back"], o["result"], label
        assert_equal [o["flash"], o["cancelled"]], [got.error, got.cancel ? [got.cancel.first] : []], label
      end
    end
  end

  def test_new_form_matches_the_old_controller
    cases = READERS.map { |rid, *| ["new", { "reader_id" => rid }] }
    out = old(cases)
    cases.each_with_index do |(_, params), i|
      o = out[i]
      got = A.new_form(subs_of(params["reader_id"]), on: TODAY)
      if got.redirect
        assert_equal ["redirect", ["edit_admin_subscription", got.subscription.id]], o["result"], o.inspect
      else
        assert_equal ["render", "subscriptions/new"], o["result"], o.inspect
        assert_equal [TODAY.to_s, "2026-12-31"], [got.form.begins_on.to_s, got.form.expires_on.to_s]
        assert_equal form_of(o["shown"]).first(2), port_form(got.form).first(2)
      end
    end
  end

  def test_create_and_update_match_the_old_controller
    out = old([["create", { "reader_id" => 3 }], ["update", { "id" => 31 }], ["update", { "id" => 81 }],
               ["create", { "reader_id" => 3, "invalid" => true }], ["update", { "id" => 31, "invalid" => true }]])
    created = A.create(form, draft: draft(100, 40), errors: [])
    assert_equal ["redirect", ["edit_admin_order", 500]], out[0]["result"]
    assert_includes out[0]["log"], "order 500 saved"
    assert_equal [:order, nil, BigDecimal("140")], [created.redirect, created.order.replaces, created.order.amount]
    refute created.order.lines.any? { _1.kind == :surcharge }, "no card surcharge, as before"

    upgraded = A.update(find(31), form, upgrade: draft(100, -30), errors: [])
    assert_equal ["redirect", ["edit_admin_order", 501]], out[1]["result"]
    assert_includes out[1]["log"], "replaces 31"
    assert_equal [:order, 31, BigDecimal("70")], [upgraded.redirect, upgraded.order.replaces, upgraded.order.amount]

    # Fix (unpaid upgrade): the old redirect named no subscription (Rails
    # 2.3's route shortcut would make it the list's address); the port goes
    # to the subscription's page.
    got = A.update(find(81), form, upgrade: draft(100), errors: [])
    assert_equal [:show, 81, A::NOT_PAID, nil], [got.redirect, got.subscription.id, got.error, got.order]
    assert_equal [["redirect", ["admin_subscription", nil]], A::NOT_PAID],
                 [out[2]["result"], out[2]["flash"].sub("beed", "been")]

    # Fix (create errors): the old create raised; the old update rendered
    # a page that doesn't exist.
    assert_equal "ActiveRecord::RecordInvalid", out[3]["error"]
    assert_equal ["render", "edit"], out[4]["result"]
    got = A.create(form, draft: draft(100), errors: [[:base, "invalid"]])
    assert_equal [:new, nil, [[:base, "invalid"]]], [got.render, got.order, got.errors]
    got = A.update(find(31), form, upgrade: draft(100), errors: [[:base, "invalid"]])
    assert_equal [:modify, nil], [got.render, got.order]
  end

  def test_missing_and_actions
    assert_equal [:index, "subscription not found"], A.edit(nil, on: TODAY).then { [_1.redirect, _1.error] }
    assert_equal ["redirect", ["admin_subscriptions"]], old([["edit", { "id" => 999 }]])[0]["result"]
    assert_equal %i[upgrade renew print print_renewal], A.row_links(find(11), TODAY)
    assert_equal %i[renew print print_renewal], A.row_links(find(61), TODAY)
    assert_equal %i[renew print print_renewal], A.row_links(find(91), TODAY), "cancelled"
    assert_equal %i[upgrade renew print print_renewal], A.row_links(find(82), TODAY), "paid in 2000 counts, as before"
    assert_equal %i[cancel pay print print_renewal renew], A.actions(find(81), TODAY)
    assert_equal %i[upgrade print print_renewal renew], A.actions(find(11), TODAY)
  end

  def batches_old(date) = old([["batches_to_print", { "expiring_on" => date }]])[0]["batches"]

  def batches_port(date) = A.to_post(readers, expiring_on: Date.parse(date), on: TODAY, placeholder:)
                            .group_by { A.postcode(_1.first) }.transform_values { |rs| rs.map { _1.last.id } }

  # The old batches, in the port's terms: blank postcodes together, only
  # placeholder addresses (not reader 4's admin@), and not reader 2, who
  # has paid for next year.
  def fixed(batches)
    batches.each_with_object({}) { |(code, ids), h| (h[code.to_s.strip] ||= []).concat(ids) }
           .transform_values { |ids| ids - [41, 21] }.reject { |_, ids| ids.empty? }
  end

  def test_batches_match_the_old_ones
    { "2026-12-31" => { "6011" => [11], "" => [51, 111], "9016" => [72], "0610" => [3, 101, 102, 121], "3110" => [171] },
      "2025-12-31" => { "6011" => [61, 141] } }.each do |date, want|
      assert_equal want.reject { |_, ids| ids.empty? }, batches_port(date).transform_values(&:sort), date
      assert_equal fixed(batches_old(date)).transform_values(&:sort), batches_port(date).transform_values(&:sort), date
    end
    # Fix (last day): ending today, so still running. The old batch looked
    # for members with nothing running, and was empty.
    assert_equal({ "6011" => [131] }, batches_port("2026-06-15"))
    assert_empty batches_old("2026-06-15")
    # Fix (placeholders): the old batch took admin@ as a placeholder.
    assert_includes batches_old("2026-12-31")["6011"], 41
    # Fix (next year): the old check never found reader 2's paid 2027
    # subscription (Active Support, like MySQL, takes the date as midnight).
    assert_equal [21, 171], batches_old("2026-12-31")["3110"]
    refute A.next_year?(subs_of(12), TODAY), "next year's unpaid subscription doesn't count"
    assert A.next_year?(subs_of(2), TODAY)
    # The old batches had a nil postcode (JSON gives it as "") and a blank one apart.
    assert_equal({ "" => [51], "  " => [111] }, batches_old("2026-12-31").slice("", "  "))
  end

  def test_the_batch_page
    got = A.batches(readers, expiring_on: Date.new(2026, 12, 31), on: TODAY, placeholder:)
    assert_equal [["", "No postcode", 2], ["0610", "0610", 4], ["3110", "3110", 1], ["6011", "6011", 1], ["9016", "9016", 1]],
                 got.map { [_1.postcode, _1.label, _1.count] }
    assert_equal [Date.new(2026, 12, 31), Date.new(2025, 12, 31)], A.batch_dates(TODAY)
    assert_empty A.batches(readers, expiring_on: Date.new(2026, 12, 31), on: TODAY, placeholder: ->(_) { false })
                  .reject { _1.postcode == "0610" || _1.postcode == "3110" }
  end

  def test_a_batch_prints_next_years_renewals
    forms = A.batch(readers, postcode: "0610", expiring_on: Date.new(2026, 12, 31), on: TODAY, placeholder:)
    assert_equal [[18, "2027-01-01", "2027-12-31", 5], [10, "2027-01-01", "2027-12-31", 5], [10, "2027-01-01", "2027-12-31", 5],
                  [12, "2027-01-01", "2027-12-31", 5]],
                 forms.map { |r, f| [r.id, f.begins_on.to_s, f.expires_on.to_s, f.choices[:contribution]] }
    assert_equal 2, A.batch(readers, postcode: " ", expiring_on: Date.new(2026, 12, 31), on: TODAY, placeholder:).size
    assert_empty A.batch(readers, postcode: "9999", expiring_on: Date.new(2026, 12, 31), on: TODAY, placeholder:)
    lapsed = A.batch(readers, postcode: "6011", expiring_on: Date.new(2025, 12, 31), on: TODAY, placeholder:)
    # Reader 14 has paid for a subscription that starts in August, so has
    # none running today, as the old batch counted it.
    assert_equal [[6, "2026-01-01", "2026-12-31"], [14, "2026-01-01", "2026-12-31"]], lapsed.map { |r, f| [r.id, f.begins_on.to_s, f.expires_on.to_s] }

    # Fix (batch year): the old batch printed the year before, as paid.
    out = old([["print_batch", { "expiring_on" => "2026-12-31", "postcode" => "0610" }],
               ["print_batch", { "expiring_on" => "2025-12-31", "postcode" => "6011" }],
               ["print_batch", { "expiring_on" => "2026-12-31", "postcode" => "" }],
               ["print_batch", { "expiring_on" => "2026-12-31", "postcode" => "9999" }]])
    assert_equal [[3, "2025-01-01", "2025-12-31", true], [101, "2025-01-01", "2025-12-31", true], [102, "2025-01-01", "2025-12-31", true],
                  [121, "2025-01-01", "2025-12-31", true]],
                 out[0]["printed"].map { _1.values_at("id", "begins_on", "expires_on", "paid") }.sort
    # The same subscriptions. The old query had no order, so the database
    # chose; the port prints them oldest subscription first.
    assert_equal out[0]["printed"].map { _1["id"] }.sort,
                 A.to_post(readers, expiring_on: Date.new(2026, 12, 31), on: TODAY, placeholder:).select { A.postcode(_1.first) == "0610" }.map { _1.last.id }
    assert_equal [[61, "2024-01-01", "2024-12-31", true], [141, "2024-01-01", "2024-12-31", true]], out[1]["printed"].map { _1.values_at("id", "begins_on", "expires_on", "paid") }
    # Fix (no postcode): the old page failed for a blank or unknown postcode.
    assert_equal %w[NoMethodError NoMethodError], [out[2]["error"], out[3]["error"]]
  end
end
