module RadiantMembershipManager
  # A subscription and its order made for someone without the subscription
  # form (Dean, 26 December 2026): on approving their application, and to
  # renew where the organisation takes no payments on its website. One that
  # costs nothing is paid at once, as every such order is, which puts them
  # in their groups. Any other is an unpaid invoice, and they join when
  # it's marked paid.
  class Enrolment
    attr_reader :reader, :pricing

    def initialize(reader, pricing: Pricing.new)
      @reader = reader
      @pricing = pricing
    end

    # From today to the end of the year. level: where there are several.
    # amount: what to charge, if not the price.
    #
    # Late in the year, when what's left of it is too short to charge for,
    # it runs to the end of next year at next year's price, unless
    # membership is free.
    def join(level: nil, amount: nil, on: Date.current) = make(joining_form(level, on), amount:)

    # A year of the subscription they had, with the same choices, but no
    # contribution, which they'd choose each time.
    def renew(subscription, year:) = make(renewal_form(subscription, year))
    def renewal_price(subscription, year:) = pricing.quote(reader, renewal_form(subscription, year)).total

    def price(level: nil, on: Date.current) = pricing.quote(reader, joining_form(level, on)).total

    # The day it would run to.
    def expires_on(level: nil, on: Date.current) = joining_form(level, on).expires_on

    private

    def renewal_form(subscription, year)
      form = AdminSubscriptions.renewal_form(subscription.to_rule, year)
      form.with(choices: { **MemberSubscriptions.without_contribution(form.choices), **everyones_magazine })
    end

    def joining_form(level, on)
      term = Term.rest_of_year(on)
      form = MemberSubscriptions::Form.new(begins_on: term.begins_on, expires_on: term.expires_on, choices: { level: level.presence, **everyones_magazine })
      return form if pricing.quote(reader, form).total.positive?

      longer = form.with(expires_on: Term.year(on.year + 1).expires_on)
      pricing.quote(reader, longer).total.positive? ? longer : form
    end

    # An electronic magazine every member gets, so they join its group.
    def everyones_magazine = { magazine: pricing.magazine&.for_every_member }.compact

    def make(form, amount: nil)
      lines = charge(pricing.quote(reader, form), amount)
      Subscription.transaction do
        subscription = Subscription.new(reader:, begins_on: form.begins_on, expires_on: form.expires_on)
        subscription.choices = form.choices
        subscription.save!
        order = Order.new(subscription:)
        order.lines_from(lines)
        order.save!
        subscription.reload
      end
    end

    # The price's lines, or one line for a different amount: the level's,
    # so it has its description and account.
    def charge(draft, amount)
      return draft.lines if amount.nil? || amount == draft.total

      line = draft.lines.find { _1.kind == :level } || draft.lines.first
      line ||= Line.new(kind: :extra, key: "membership", description: I18n.t("radiant_membership_manager.joining.membership"), unit_amount: 0)
      [line.with(quantity: 1, unit_amount: RadiantMembershipManager.amount(amount))]
    end
  end
end
