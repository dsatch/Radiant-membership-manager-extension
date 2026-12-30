module RadiantMembershipManager
  # What the member's and the admin subscription pages share: reading the
  # posted subscription form, pricing it, drawing it and saving a purchase,
  # for a reader (form_reader: the signed-in member, or the reader an
  # admin is working on).
  module SubscriptionForms
    extend ActiveSupport::Concern

    included do
      helper_method :pricing
    end

    private

    def today = Date.current
    def pricing = @pricing ||= Pricing.new

    # A subscription record for a form, to draw it (not saved).
    def subscription_for(form)
      Subscription.new(reader: form_reader, begins_on: form.begins_on, expires_on: form.expires_on).tap do |sub|
        sub.choices = form.choices
      end
    end

    # A price, or nil and what the price calculator refused.
    def priced
      [yield, nil]
    rescue PriceCalculator::InvalidChoice => e
      [nil, e.message]
    end

    # Saves a purchase: the reused abandoned subscription and its order, or
    # a new subscription (replacing the running one, for an upgrade) and a
    # new order. Gives [subscription, order].
    def save(purchase)
      form = purchase.form
      ActiveRecord::Base.transaction do
        sub = purchase.subscription_id ? form_reader.subscriptions.find(purchase.subscription_id) : form_reader.subscriptions.new
        sub.assign_attributes(begins_on: form.begins_on, expires_on: form.expires_on)
        sub.choices = form.choices
        sub.save!
        order = (purchase.order_id && Order.find(purchase.order_id)) || Order.new(subscription: sub)
        order.old_subscription_id = purchase.replaces if purchase.replaces
        order.lines_from(purchase.lines)
        order.find_payer if order.persisted?
        # The accounts already have its invoice, to be brought up to date.
        order.needs_accounts_update = true if purchase.update_accounts
        order.save!
        [sub, order]
      end
    end

    # The form's subscription, as MemberSubscriptions takes it.
    def posted_form
      posted = subscription_params
      term = Term.rest_of_year(today)
      MemberSubscriptions::Form.new(begins_on: date(posted[:begins_on]) || term.begins_on,
                                    expires_on: date(posted[:expires_on]) || term.expires_on, choices: form_choices)
    end

    def subscription_params = (params[:subscription].respond_to?(:to_unsafe_h) ? params[:subscription].to_unsafe_h.symbolize_keys : {})

    # The choices posted, or none.
    def form_choices
      posted = subscription_params
      return {} if posted.empty?

      groups = Array(posted[:group_ids]).reject(&:blank?).map(&:to_i)
      main = posted[:main_group_id].presence&.to_i
      { level: posted[:level].presence, add_ons: Array(posted[:add_ons]).reject(&:blank?),
        magazine: magazine_choice(posted),
        magazine_only: posted[:magazine_only] == "1", main_group: main, groups: groups - [main],
        contribution: (amount(posted[:contribution_amount]) if posted[:contribute] == "1"),
        contribution_is_donation: posted[:contribution_is_donation] == "1" }
    end

    # An electronic magazine has no delivery to choose, so it's only
    # whether they want it, if that's asked.
    def magazine_choice(posted)
      magazine = pricing.magazine
      if magazine&.electronic?
        wanted = magazine.member_pricing != :optional || posted[:receive_magazine] == "1"
        return (Magazine::Choice.new(tier: Magazine::ELECTRONIC) if wanted)
      end

      tier = posted[:magazine_tier].presence if posted.fetch(:receive_magazine, "1") == "1"
      tier && Magazine::Choice.new(tier:, copies: [posted[:magazine_copies].to_i, 1].max)
    end

    # The products asked for, from fields such as products[3_amount].
    def products
      posted = params[:products].respond_to?(:to_unsafe_h) ? params[:products].to_unsafe_h : {}
      known = posted.select { |field, _| pricing.products.key?(field.to_i) }
      MemberSubscriptions.products_from_params(known, pricing.products)
    end

    def date(value) = (Date.iso8601(value.to_s) rescue nil)
    def amount(value) = (BigDecimal(value.to_s) rescue nil)
  end
end
