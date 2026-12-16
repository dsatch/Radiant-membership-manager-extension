require "date"
require "active_support"
require "active_support/number_helper"

module RadiantMembershipManager
  # What the member's subscription pages do, for the engine to draw: the
  # subscription page, cancelling, the buy, renew and add-features forms,
  # their price quotes, buying and upgrading, and choosing what to print.
  # Ported from NZFFA's SubscriptionsController (bf0b6f3, the same on
  # Specialty Timbers' production branch) and the Subscription model's
  # lookups it uses, on the ported pricing: PriceCalculator, Upgrade and
  # Surcharge.
  #
  # Each page gives an Outcome: a form to show or where to go, with any
  # error, and what to save. The engine saves, renders and redirects.
  #
  # Unchanged apart from six fixes Dean Satchell decided on 17 December
  # 2026, each marked "Fix".
  module MemberSubscriptions
    # A reader's subscription. paid_on: its order's paid date.
    # choices: what was chosen, as PriceCalculator#quote takes it
    # (level:, add_ons:, magazine:, main_group:, groups:, ...), plus
    # contribution:.
    Subscription = Data.define(:id, :begins_on, :expires_on, :cancelled_on, :paid_on, :order_id, :xero_id, :choices) do
      def initialize(id:, begins_on:, expires_on:, cancelled_on: nil, paid_on: nil, order_id: nil, xero_id: nil, choices: {})
        super
      end

      def paid? = !paid_on.nil?
      def cancelled? = !cancelled_on.nil?
      def term = Term.new(begins_on:, expires_on:)

      # How the old database queries counted a subscription as paid.
      def paid_in_records? = !paid_on.nil? && paid_on > Date.new(2001, 1, 1)

      def active_on?(on) = !cancelled? && paid_in_records? && begins_on <= on && on <= expires_on
    end

    # A form to fill in: the subscription's term and choices, and whether
    # it reuses an abandoned unpaid subscription.
    Form = Data.define(:begins_on, :expires_on, :choices, :reuses) do
      def initialize(begins_on:, expires_on:, choices: {}, reuses: nil) = super
    end

    # render: :index, :new, :modify or :print; redirect: :index,
    # :payment (for order) or :print (for subscription); error: the
    # message to show. The rest say what to save.
    Outcome = Data.define(:render, :redirect, :error, :form, :subscription, :cancel, :order, :errors) do
      def initialize(render: nil, redirect: nil, error: nil, form: nil, subscription: nil, cancel: nil, order: nil, errors: [])
        super
      end
    end

    # What to save for a purchase: the subscription (a new one, or the
    # id of the abandoned one it replaces), the order's lines and total,
    # and whether to update its Xero invoice.
    Order = Data.define(:subscription_id, :order_id, :form, :lines, :amount, :update_xero, :replaces)

    BY_DIRECT_CREDIT = "Print and pay by direct credit"
    NO_ACTIVE = "No active subscription found"
    NO_PREVIOUS = "No previous subscription found"

    module_function

    # The old Subscription lookups, over a reader's subscriptions; the
    # newest is the one with the highest id.
    def latest(subs) = subs.max_by(&:id)
    def most_recent(subs) = latest(subs.reject(&:cancelled?))
    def last_paid(subs) = latest(subs.select { !_1.cancelled? && _1.paid_in_records? })
    def active(subs, on) = latest(subs.select { _1.active_on?(on) })
    def paid_ever(subs) = subs.select { !_1.cancelled? && _1.paid_in_records? }.sort_by(&:id)

    # The reader's abandoned subscription: the most recent uncancelled
    # one, if it isn't paid, which buying again reuses.
    def abandoned(subs)
      sub = most_recent(subs)
      sub unless sub.nil? || sub.paid?
    end

    # The subscription page: the subscription to show, and its options.
    # Fix (cancel button): a cancelled subscription isn't shown, so after
    # cancelling the page offers to buy or renew. Fix (add features):
    # offered only for a subscription running today.
    # Gives { subscription:, options:, invoices: }; options are :buy,
    # :renew, :modify, :pay and :cancel.
    def page(subs, on:)
      sub = most_recent(subs)
      options =
        # The old page offered renewal here if a paid subscription existed,
        # which can't happen: the page shows any uncancelled one.
        if sub.nil? then [:buy]
        elsif sub.paid? then sub.active_on?(on) ? %i[modify renew] : [:renew]
        else %i[pay cancel]
        end
      { subscription: sub, options:, invoices: paid_ever(subs) }
    end

    # Fix (cancel button): cancels the unpaid subscription the page offers
    # to cancel; the old action looked for a paid one, so did nothing.
    # As before, a running paid subscription can't be cancelled.
    def cancel(subs, on:)
      sub = abandoned(subs)
      return Outcome.new(redirect: :index, cancel: [sub.id, on]) if sub
      return Outcome.new(redirect: :index, error: "You cannot cancel a paid subscription.. only modify it") if active(subs, on)

      Outcome.new(redirect: :index)
    end

    # The add-features form: the current subscription from today, with no
    # contribution.
    def modify(subs, on:)
      sub = active(subs, on)
      return Outcome.new(redirect: :index, error: NO_ACTIVE) unless sub

      Outcome.new(render: :modify, form: Form.new(begins_on: on, expires_on: sub.expires_on, choices: without_contribution(sub.choices)))
    end

    # The renewal: next year's subscription if one is running, otherwise
    # this year's, with the same choices; the renew page drops the
    # contribution, the printed form keeps it, as before.
    def renewal(subs, on:, keep_contribution: false)
      if (sub = active(subs, on))
        year = on.year + 1
      elsif (sub = most_recent(subs))
        year = on.year
      else
        return nil
      end
      term = Term.year(year)
      choices = keep_contribution ? sub.choices : without_contribution(sub.choices)
      Form.new(begins_on: term.begins_on, expires_on: term.expires_on, choices:)
    end

    def renew(subs, on:)
      form = renewal(subs, on:)
      form ? Outcome.new(render: :new, form:) : Outcome.new(redirect: :index, error: NO_PREVIOUS)
    end

    # The printable renewal form. Fix (crashes): with nothing to renew,
    # it says so, where the old page failed.
    def print_renewal(subs, on:)
      form = renewal(subs, on:, keep_contribution: true)
      form ? Outcome.new(render: :print, form:) : Outcome.new(redirect: :index, error: NO_PREVIOUS)
    end

    # The printable form for a subscription: the one asked for, which must
    # be the reader's (:not_found otherwise, as before), or the last paid.
    def print(subs, id: nil)
      sub = id ? subs.find { _1.id == id.to_i } || (return :not_found) : last_paid(subs)
      sub ? Outcome.new(render: :print, subscription: sub) : Outcome.new(redirect: :index, error: NO_ACTIVE)
    end

    # The buy form: refused while a subscription is running; otherwise the
    # abandoned one's choices, or a new subscription to the end of the
    # year.
    def new_form(subs, on:, choices: {})
      if active(subs, on)
        return Outcome.new(redirect: :index, error: "You cannot create a new subscription if you currently have a subscription.")
      end

      if (sub = abandoned(subs))
        return Outcome.new(render: :new, form: Form.new(begins_on: sub.begins_on, expires_on: sub.expires_on, choices: sub.choices, reuses: sub.id))
      end
      term = Term.rest_of_year(on)
      Outcome.new(render: :new, form: Form.new(begins_on: term.begins_on, expires_on: term.expires_on, choices:))
    end

    def without_contribution(choices) = choices.merge(contribution: nil)

    # The products a form asked for, from fields such as "3_amount" => "2".
    def products_from_params(params, catalogue)
      (params || {}).each_with_object({}) do |(field, quantity), products|
        next unless quantity.to_i.positive?

        product = catalogue.fetch(field.to_i)
        products[product] = quantity.to_i
      end
    end

    def money(amount) = ActiveSupport::NumberHelper.number_to_currency(amount)
    def date(day) = day.strftime("%e %B %Y").strip

    # The buy form's price quote. draft: the PriceCalculator's quote.
    def quote(draft, form, surcharge:)
      { price: money(draft.total), credit_card_fee: money(surcharge.line_for(draft)&.amount || 0),
        expires_on: date(form.expires_on), begins_on: date(form.begins_on) }
    end

    # The add-features form's quote. price: the new subscription's full
    # price; upgrade: Upgrade#quote's draft for it, from the signed-in
    # reader's running subscription. The credit is what that
    # subscription's unused part takes off.
    #
    # Fix (others' quotes): the old quote took a reader id from the
    # request, so anyone signed in could see another member's credit; the
    # engine passes the signed-in reader's own.
    def quote_upgrade(price, upgrade, form, surcharge:)
      credit = price.total - upgrade.lines.sum(BigDecimal("0"), &:amount)
      { price: money(price.total), credit_card_fee: money(surcharge.line_for(upgrade)&.amount || 0), credit: money(credit),
        upgrade_price: money(upgrade.total), expires_on: date(form.expires_on), begins_on: date(form.begins_on) }
    end

    # Buying a subscription. form: what was asked for; draft: its price;
    # errors: what's wrong with it (see errors); commit: the button
    # pressed. A subscription the reader has already paid for, covering
    # the whole term, stops it. An abandoned subscription is reused, with
    # its order, so Xero gets no second invoice.
    #
    # Fix (abandoned retries): the checks come before anything changes;
    # the old page changed the abandoned subscription, and cleared its
    # groups, first.
    #
    # Fix (surcharge): paying by card adds the surcharge on what the member
    # pays, products included, as the quote shows. The old page left
    # products out.
    def create(subs, form, draft:, errors:, commit:, surcharge:)
      covered = subs.any? do |s|
        !s.cancelled? && s.paid_in_records? && s.begins_on <= form.begins_on && s.expires_on >= form.expires_on
      end
      return Outcome.new(redirect: :index, error: "You already have an active subscription for this time") if covered
      return Outcome.new(render: :new, form:, errors:) if errors.any?

      reused = abandoned(subs)
      by_card = commit != BY_DIRECT_CREDIT
      surcharge.apply(draft) if by_card
      order = Order.new(subscription_id: reused&.id, order_id: reused&.order_id, form:, lines: draft.lines, amount: draft.total,
                        update_xero: !reused&.xero_id.nil?, replaces: nil)
      Outcome.new(redirect: by_card ? :payment : :print, order:)
    end

    # Upgrading the running subscription to the form's choices, from
    # today. upgrade: Upgrade#quote's draft.
    # Fix (crashes): with no running subscription it says so; the old
    # page failed.
    #
    # Fix (surcharge): the surcharge is on what the member pays after
    # their credit, as the quote shows. The old page charged it on the new
    # subscription's full price.
    def upgrade(subs, form, upgrade:, errors:, commit:, surcharge:, on:)
      current = active(subs, on)
      return Outcome.new(redirect: :index, error: NO_ACTIVE) unless current
      return Outcome.new(render: :modify, form:, errors:) if errors.any?

      by_card = commit != BY_DIRECT_CREDIT
      surcharge.apply(upgrade) if by_card
      order = Order.new(subscription_id: nil, order_id: nil, form:, lines: upgrade.lines, amount: upgrade.total,
                        update_xero: false, replaces: current.id)
      Outcome.new(redirect: by_card ? :payment : :print, order:)
    end

    # What's wrong with a form: a contribution below zero, and any choice
    # the price calculator refuses (given as its message).
    def errors(form, refused: nil)
      problems = []
      contribution = form.choices[:contribution]
      problems << [:contribution, "must be greater than or equal to 0"] if contribution && contribution.negative?
      problems << [:base, refused] if refused
      problems
    end
  end
end
