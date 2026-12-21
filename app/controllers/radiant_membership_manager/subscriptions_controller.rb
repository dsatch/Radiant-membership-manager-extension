module RadiantMembershipManager
  # The member's subscription pages (MemberSubscriptions), at the old
  # addresses: the subscription page, cancelling, the buy, renew and
  # add-features forms, their price quotes, buying and upgrading, and the
  # printable invoice and renewal form. Ported from SubscriptionsController
  # (Specialty Timbers' production branch; NZFFA's at bf0b6f3 is the same).
  #
  # The renew and print pages also take a reader's emailed link (reader_id
  # and token), signing them in, as before.
  class SubscriptionsController < RadiantReader::ApplicationController
    helper RadiantMembershipManager::MembershipHelper
    helper RadiantMembershipManager::SubscriptionsHelper

    TOKEN_PAGES = %i[renew print print_renewal].freeze

    skip_before_action :require_reader, only: TOKEN_PAGES
    # The reader's pages are open on index, which this one isn't.
    before_action :require_reader, only: :index
    before_action :sign_in_from_token, only: TOKEN_PAGES

    def index
      @page = MemberSubscriptions.page(rules, on: today)
      @subscription = record(@page[:subscription])
    end

    def cancel
      outcome = MemberSubscriptions.cancel(rules, on: today)
      if outcome.cancel
        id, on = outcome.cancel
        current_reader.subscriptions.find(id).cancel!(on)
      end
      go(outcome)
    end

    def modify
      show_form MemberSubscriptions.modify(rules, on: today), upgrade_subscriptions_path
    end

    def renew
      show_form MemberSubscriptions.renew(rules, on: today), subscriptions_path
    end

    def new
      show_form MemberSubscriptions.new_form(rules, on: today, choices: form_choices), subscriptions_path
    end

    def print
      outcome = MemberSubscriptions.print(rules, id: params[:id].presence)
      raise ActiveRecord::RecordNotFound if outcome == :not_found
      return go(outcome) if outcome.redirect

      @subscription = record(outcome.subscription)
      @order = @subscription.order
      render :print, layout: false
    end

    def print_renewal
      outcome = MemberSubscriptions.print_renewal(rules, on: today)
      return go(outcome) if outcome.redirect

      @subscription = subscription_for(outcome.form)
      @order = Order.new(subscription: @subscription)
      @order.lines_from(pricing.quote(current_reader, outcome.form).lines)
      render :print, layout: false
    end

    def quote_new
      form = posted_form
      render json: MemberSubscriptions.quote(pricing.quote(current_reader, form, products:), form, surcharge: pricing.surcharge)
    rescue PriceCalculator::InvalidChoice => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    # The signed-in reader's own credit, from their running subscription.
    def quote_upgrade
      form = posted_form
      current = Subscription.active_subscription_for(current_reader, today)
      return head(:not_found) unless current

      price = pricing.quote(current_reader, form, products:)
      upgrade = pricing.upgrade_quote(current_reader, current, form, on: today, products:)
      render json: MemberSubscriptions.quote_upgrade(price, upgrade, form, surcharge: pricing.surcharge)
    rescue PriceCalculator::InvalidChoice => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    def create
      form = posted_form
      draft, refused = priced { pricing.quote(current_reader, form, products:) }
      outcome = MemberSubscriptions.create(rules, form, draft:, errors: MemberSubscriptions.errors(form, refused:),
                                                        commit: params[:commit], surcharge: pricing.surcharge)
      return show_form(outcome, subscriptions_path) if outcome.render

      go(outcome, save(outcome.order))
    end

    def upgrade
      form = posted_form
      current = Subscription.active_subscription_for(current_reader, today)
      draft, refused = current ? priced { pricing.upgrade_quote(current_reader, current, form, on: today, products:) } : [nil, nil]
      outcome = MemberSubscriptions.upgrade(rules, form, upgrade: draft, errors: MemberSubscriptions.errors(form, refused:),
                                                         commit: params[:commit], surcharge: pricing.surcharge, on: today)
      return show_form(outcome, upgrade_subscriptions_path) if outcome.render

      go(outcome, outcome.order && save(outcome.order))
    end

    private

    def today = Date.current
    def pricing = @pricing ||= Pricing.new
    helper_method :pricing

    def subscriptions = current_reader.subscriptions.includes(:order, :group_subscriptions)
    def rules = subscriptions.map(&:to_rule)
    def record(rule) = rule && subscriptions.find(rule.id)

    # A subscription record for a form, to draw it (not saved).
    def subscription_for(form)
      Subscription.new(reader: current_reader, begins_on: form.begins_on, expires_on: form.expires_on).tap do |sub|
        sub.choices = form.choices
      end
    end

    # A price, or nil and what the price calculator refused.
    def priced
      [yield, nil]
    rescue PriceCalculator::InvalidChoice => e
      [nil, e.message]
    end

    def show_form(outcome, action_path)
      return go(outcome) if outcome.redirect

      @action_path = action_path
      @subscription = subscription_for(outcome.form)
      outcome.errors.each { |attribute, message| @subscription.errors.add(attribute, message) }
      render outcome.render
    end

    def go(outcome, saved = nil)
      flash[:error] = outcome.error if outcome.error
      redirect_to(
        case outcome.redirect
        # Without online payments the card button isn't shown; a card
        # purchase posted anyway is printed to pay by direct credit.
        when :payment
          OnlinePayments.available? ? make_payment_order_path(saved.last) : print_subscriptions_path(id: saved.first.id)
        when :print then print_subscriptions_path(id: saved.first.id)
        else subscriptions_path
        end
      )
    end

    # Saves a purchase: the reused abandoned subscription and its order, or
    # a new subscription (replacing the running one, for an upgrade) and a
    # new order. Gives [subscription, order].
    def save(purchase)
      form = purchase.form
      ActiveRecord::Base.transaction do
        sub = purchase.subscription_id ? current_reader.subscriptions.find(purchase.subscription_id) : current_reader.subscriptions.new
        sub.assign_attributes(begins_on: form.begins_on, expires_on: form.expires_on)
        sub.choices = form.choices
        sub.save!
        order = (purchase.order_id && Order.find(purchase.order_id)) || Order.new(subscription: sub)
        order.old_subscription_id = purchase.replaces if purchase.replaces
        order.lines_from(purchase.lines)
        # The Xero sync updates the invoice it already has.
        order.needs_xero_update = true if purchase.update_xero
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
      tier = posted[:magazine_tier].presence if posted.fetch(:receive_magazine, "1") == "1"
      { level: posted[:level].presence, add_ons: Array(posted[:add_ons]).reject(&:blank?),
        magazine: tier && Magazine::Choice.new(tier:, copies: [posted[:magazine_copies].to_i, 1].max),
        magazine_only: posted[:magazine_only] == "1", main_group: main, groups: groups - [main],
        contribution: (amount(posted[:contribution_amount]) if posted[:contribute] == "1"),
        contribution_is_donation: posted[:contribution_is_donation] == "1" }
    end

    # The products asked for, from fields such as products[3_amount].
    def products
      posted = params[:products].respond_to?(:to_unsafe_h) ? params[:products].to_unsafe_h : {}
      known = posted.select { |field, _| pricing.products.key?(field.to_i) }
      MemberSubscriptions.products_from_params(known, pricing.products)
    end

    def date(value) = (Date.iso8601(value.to_s) rescue nil)
    def amount(value) = (BigDecimal(value.to_s) rescue nil)

    def sign_in_from_token
      return unless params[:reader_id] && params[:token]

      reader = RadiantReader::Reader.find_by(id: params[:reader_id].to_s, perishable_token: params[:token].to_s)
      if reader
        self.current_reader = reader
      else
        flash[:error] = "Could not log in with that token. Please try logging in manually."
      end
    ensure
      require_reader
    end
  end
end
