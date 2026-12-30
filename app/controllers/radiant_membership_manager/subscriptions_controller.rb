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
    include SubscriptionForms
    include TokenSignIn

    TOKEN_PAGES = %i[renew print print_renewal].freeze

    skip_before_action :require_reader, only: TOKEN_PAGES
    # The reader's pages are open on index, which this one isn't.
    before_action :require_reader, only: :index
    before_action :sign_in_from_token, only: TOKEN_PAGES
    before_action :require_open_subscriptions, only: %i[new create quote_new]
    before_action :require_subscribing, only: %i[new create quote_new renew modify upgrade quote_upgrade cancel]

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
      @for_member = true
      render :print, layout: false
    end

    def print_renewal
      outcome = MemberSubscriptions.print_renewal(rules, on: today)
      return go(outcome) if outcome.redirect

      @subscription = subscription_for(outcome.form)
      @order = Order.new(subscription: @subscription)
      @order.lines_from(pricing.quote(current_reader, outcome.form).lines)
      @for_member = true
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
      errors = MemberSubscriptions.errors(form, refused:) + address_errors(form)
      outcome = MemberSubscriptions.create(rules, form, draft:, errors:, commit: button(form), surcharge: pricing.surcharge)
      return show_form(outcome, subscriptions_path) if outcome.render

      go(outcome, outcome.order && save_with_address(outcome.order))
    end

    def upgrade
      form = posted_form
      current = Subscription.active_subscription_for(current_reader, today)
      draft, refused = current ? priced { pricing.upgrade_quote(current_reader, current, form, on: today, products:) } : [nil, nil]
      errors = MemberSubscriptions.errors(form, refused:) + address_errors(form, upgrading: true)
      outcome = MemberSubscriptions.upgrade(rules, form, upgrade: draft, errors:, commit: button(form), surcharge: pricing.surcharge, on: today)
      return show_form(outcome, upgrade_subscriptions_path) if outcome.render

      go(outcome, outcome.order && save_with_address(outcome.order))
    end

    private

    def joining = @joining ||= Joining.new(current_reader)
    def organisation = pricing.organisation

    # The address the form asks for (Dean, 31 December 2026). Someone
    # joining gives it first (JoiningController) if every member must. The
    # form asks a member renewing, or anyone once they choose a magazine to
    # be posted. Its problems, for the form to show.
    def address_errors(form, upgrading: false)
      posted_to = !form.choices[:magazine].nil? && organisation.address_to_post_to?
      return [] unless current_reader.address_missing? && (posted_to || (!upgrading && organisation.address_from_everyone?))

      posted = params[:reader].respond_to?(:permit) ? params[:reader].permit(*JoiningController::ADDRESS_FIELDS).to_h : {}
      current_reader.assign_attributes(posted)
      current_reader.address_needed = @new_address = true
      current_reader.valid? ? [] : current_reader.errors.full_messages.map { [:base, _1] }
    end

    def save_with_address(purchase)
      ActiveRecord::Base.transaction do
        current_reader.save! if @new_address
        save(purchase)
      end
    end

    # Where the form asks for an address they haven't given: "form" for
    # everyone, "magazine" for whoever's having it posted, or nil. One
    # that's typed isn't saved until the form is accepted.
    def asks_address(upgrading)
      return unless @new_address || current_reader.address_missing?
      return "form" if !upgrading && organisation.address_from_everyone?

      "magazine" if organisation.address_to_post_to?
    end

    def require_open_subscriptions = OpenToPublic.subscriptions? || render(:closed, status: :forbidden, formats: :html)

    # Choosing a subscription is for organisations that take payments here
    # and people who may (Joining): anyone else goes to where they can join
    # or renew.
    def require_subscribing
      renewing = action_name == "renew"
      return redirect_to(renewing ? renew_membership_path : join_path) unless pricing.organisation.take_payments?
      return unless renewing || %w[new create quote_new].include?(action_name)

      # Someone joining gives an address first; the form asks for it when
      # they're renewing.
      joins_first = !renewing && joining.address_missing? && !%i[member renew invoice].include?(joining.state)
      redirect_to join_path if !joining.may_subscribe? || joins_first
    end

    # Somebody else who pays chooses how to, later (Paying).
    def button(form) = current_reader.payer_on(form.begins_on) ? MemberSubscriptions::BY_DIRECT_CREDIT : params[:commit]

    def form_reader = current_reader
    def subscriptions = current_reader.subscriptions.includes(:order, :group_subscriptions)
    def rules = subscriptions.map(&:to_rule)
    def record(rule) = rule && subscriptions.find(rule.id)

    def show_form(outcome, action_path)
      return go(outcome) if outcome.redirect

      @action_path = action_path
      @subscription = subscription_for(outcome.form)
      @payer = current_reader.payer_on(@subscription.begins_on)
      @asks_address = asks_address(outcome.render == :modify)
      current_reader.address_needed = true if @asks_address # so the form says what's needed
      outcome.errors.each { |attribute, message| @subscription.errors.add(attribute, message) }
      render outcome.render
    end

    def go(outcome, saved = nil)
      flash[:error] = outcome.error if outcome.error
      if saved && (payer = saved.last.payer) && !saved.last.paid?
        sent = Paying.email_invoice(saved.last.subscription.reload)
        flash[:notice] = helpers.mt(sent ? "paying.invoice_sent" : "paying.invoice_made", payer: payer.name)
        return redirect_to(subscriptions_path)
      end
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
  end
end
