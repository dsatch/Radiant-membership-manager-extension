require "date"

module RadiantMembershipManager
  # What the admin subscription pages do, for the engine to draw: the list,
  # a subscription's page, creating, renewing and upgrading a reader's
  # subscription, cancelling an unpaid one, printing, and the batches of
  # renewal forms to post. Ported from NZFFA's Admin::SubscriptionsController
  # (bf0b6f3, the same on Specialty Timbers' production branch apart from
  # its settings' name) and the Subscription lookups it uses. Re-applying
  # subscription groups is ReapplyGroups.
  #
  # Pages give MemberSubscriptions' Outcome and Form: a form to show or
  # where to go, with any error, and what to save. redirect: :index,
  # :show (subscription), :edit (the upgrade form, for subscription),
  # :back or :order (to edit the order saved).
  #
  # Unchanged apart from fixes Dean Satchell decided on 17 December 2026,
  # each marked "Fix".
  module AdminSubscriptions
    M = MemberSubscriptions
    PER_PAGE = 30
    NOT_PAID = "You cannot upgrade a subscription if it has not been paid"

    # A reader the renewal batches look at: their postcode, email address,
    # whether they've opted out of renewal emails, and their subscriptions.
    BatchReader = Data.define(:id, :postcode, :email, :disallow_renewal_mails, :subscriptions)

    # One batch to print: postcode is the key the batch is asked for by
    # ("" for readers without one), label what the page shows.
    Batch = Data.define(:postcode, :label, :count)

    module_function

    # Paid in the old instance checks (any paid date), as opposed to the
    # old queries (a paid date after 2001), which Subscription#active_on?
    # follows.
    def running?(sub, on) = !sub.cancelled? && sub.paid? && sub.begins_on <= on && on <= sub.expires_on
    def can_upgrade?(sub, on) = running?(sub, on)

    # The list: the subscriptions, newest first, a page at a time.
    # Fix (page links): the old list had no links to the other pages.
    # Gives { subscriptions:, page:, pages: }.
    def list(subs, page: 1)
      pages = [(subs.size + PER_PAGE - 1) / PER_PAGE, 1].max
      page = page.to_i.clamp(1, pages)
      { subscriptions: subs.sort_by { -_1.id }.slice((page - 1) * PER_PAGE, PER_PAGE) || [], page:, pages: }
    end

    # A row's links on the list: :upgrade (for a running paid one), :renew,
    # :print and :print_renewal.
    def row_links(sub, on) = [(:upgrade if can_upgrade?(sub, on)), :renew, :print, :print_renewal].compact

    # A subscription's page: its actions.
    # Fix (cancel link): an unpaid one offers :cancel, which works; the old
    # link left out the reader, so it couldn't.
    def actions(sub, on)
      [(:cancel unless sub.paid?), (:pay unless sub.paid?), (:upgrade if can_upgrade?(sub, on)),
       :print, :print_renewal, :renew].compact
    end

    # The new subscription form for a reader: their running subscription's
    # upgrade form if they have one, otherwise a new subscription from
    # today to the end of the year.
    def new_form(subs, on:, choices: {})
      if (sub = M.active(subs, on))
        return M::Outcome.new(redirect: :edit, subscription: sub)
      end

      term = Term.rest_of_year(on)
      M::Outcome.new(render: :new, form: M::Form.new(begins_on: term.begins_on, expires_on: term.expires_on, choices:))
    end

    # The upgrade form: the subscription from today, with no contribution.
    # Unlike the member's page, an admin can upgrade any paid subscription,
    # as before.
    def edit(sub, on:)
      return M::Outcome.new(redirect: :index, error: "subscription not found") unless sub
      return M::Outcome.new(redirect: :show, subscription: sub, error: NOT_PAID) unless sub.paid?

      M::Outcome.new(render: :modify, subscription: sub,
                     form: M::Form.new(begins_on: on, expires_on: sub.expires_on, choices: M.without_contribution(sub.choices)))
    end

    # The renewal form: the year after the one the subscription begins in,
    # with the same choices, the contribution included.
    def renew(sub)
      term = Term.year(sub.begins_on.year + 1)
      M::Outcome.new(render: :new, form: M::Form.new(begins_on: term.begins_on, expires_on: term.expires_on, choices: sub.choices))
    end

    # The printable subscription form: the subscription and its order.
    def print(sub) = M::Outcome.new(render: :print, subscription: sub)

    # The printable renewal form: the year after the subscription ends,
    # with the same choices, priced afresh.
    def print_renewal(sub)
      M::Outcome.new(render: :print, form: renewal_form(sub, sub.expires_on.year + 1))
    end

    def renewal_form(sub, year)
      term = Term.year(year)
      M::Form.new(begins_on: term.begins_on, expires_on: term.expires_on, choices: sub.choices)
    end

    # Creating a subscription for a reader. draft: its price, products
    # included; there's no card surcharge, as an admin enters the payment
    # on the order. Goes to the order to edit it.
    # Fix (create errors): a form with errors is shown again with them;
    # the old page failed.
    def create(form, draft:, errors:)
      return M::Outcome.new(render: :new, form:, errors:) if errors.any?

      M::Outcome.new(redirect: :order, order: order(form, draft, replaces: nil))
    end

    # Upgrading a paid subscription to the form's choices. upgrade:
    # Upgrade#quote's draft. Goes to the order to edit it.
    # Fix (unpaid upgrade): an unpaid one goes back to its page with the
    # message; the old redirect named no subscription.
    # Fix (create errors): a form with errors is shown again with them;
    # the old page looked for a page that doesn't exist.
    def update(current, form, upgrade:, errors:)
      return M::Outcome.new(redirect: :show, subscription: current, error: NOT_PAID) unless current.paid?
      return M::Outcome.new(render: :modify, subscription: current, form:, errors:) if errors.any?

      M::Outcome.new(redirect: :order, order: order(form, upgrade, replaces: current.id))
    end

    def order(form, draft, replaces:)
      M::Order.new(subscription_id: nil, order_id: nil, form:, lines: draft.lines, amount: draft.total,
                   update_accounts: false, replaces:)
    end

    # Cancelling an unpaid subscription; a paid one can only be upgraded.
    def cancel(sub, on:)
      return M::Outcome.new(redirect: :back, error: "You cannot cancel a paid subscription.. only modify it") if sub.paid?

      M::Outcome.new(redirect: :back, cancel: [sub.id, on])
    end

    # The dates the batches page offers: the end of this year and of last.
    def batch_dates(on) = [Date.new(on.year, 12, 31), Date.new(on.year - 1, 12, 31)]

    # The subscriptions to post renewal forms for: those ending on
    # expiring_on whose readers have no real email address (placeholder:
    # a check of an address) or have opted out of renewal emails, and
    # haven't renewed. For a date still to come, a running subscription
    # whose reader hasn't paid for next year; for one past, a paid one
    # whose reader has no running subscription. A reader with two appears
    # twice, as before.
    # Fix (placeholders): only placeholder addresses count, as the page
    # said; the old query took any address at the domain.
    # Fix (last day): on the last day itself they're still running, so the
    # page isn't empty that day (Dean, 31 December 2026).
    def to_post(readers, expiring_on:, on:, placeholder:)
      readers.flat_map do |reader|
        next [] unless placeholder.call(reader.email) || reader.disallow_renewal_mails
        subs = reader.subscriptions
        ending = subs.select { !_1.cancelled? && _1.expires_on == expiring_on }
        if expiring_on < on
          next [] if M.active(subs, on)
          ending.select(&:paid_in_records?).map { [reader, _1] }
        else
          next [] if next_year?(subs, on)
          ending.select { _1.active_on?(on) }.map { [reader, _1] }
        end
      end.sort_by { |_, sub| sub.id }
    end

    # Whether the reader has paid for a subscription covering next year.
    # Fix (next year): the old query compared the end date with 23:59:59
    # on 31 December next year, which MySQL counts as later than that
    # date, so it never found one, and members who had paid for next year
    # were posted a renewal form.
    def next_year?(subs, on)
      year = Term.year(on.year + 1)
      subs.any? { !_1.cancelled? && _1.paid_in_records? && _1.begins_on >= year.begins_on && _1.expires_on >= year.expires_on }
    end

    def postcode(reader) = reader.postcode.to_s.strip

    # The batches, by postcode in order.
    # Fix (no postcode): readers without one are a batch of their own; the
    # old page listed them under a blank link that failed.
    def batches(readers, expiring_on:, on:, placeholder:)
      to_post(readers, expiring_on:, on:, placeholder:).group_by { postcode(_1.first) }.sort.map do |code, subs|
        Batch.new(postcode: code, label: code.empty? ? "No postcode" : code, count: subs.size)
      end
    end

    # One batch's renewal forms: [reader, form] for each subscription,
    # for the year after it ends, priced afresh. An unknown postcode has
    # none, where the old page failed.
    # Fix (batch year): the old batch printed the year before the one
    # ending, headed as a tax invoice, since a 2022 change.
    def batch(readers, postcode:, expiring_on:, on:, placeholder:)
      to_post(readers, expiring_on:, on:, placeholder:).select { postcode(_1.first) == postcode.to_s.strip }.map do |reader, sub|
        [reader, renewal_form(sub, sub.expires_on.year + 1)]
      end
    end
  end
end
