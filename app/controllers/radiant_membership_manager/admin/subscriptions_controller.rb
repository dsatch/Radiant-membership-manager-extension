module RadiantMembershipManager
  module Admin
    # The admin subscription pages (AdminSubscriptions), at the old
    # addresses: the list, a subscription's page, a reader's new
    # subscription, renewing, upgrading, creating, and cancelling an unpaid
    # one. Ported from Admin::SubscriptionsController (Specialty Timbers'
    # production branch), with what Dean decided on 21 December 2026:
    # administrators only, as the reader's admin pages are (the old one let
    # designers and others in); the forms' live quotes price for the reader
    # the subscription is for, with no card surcharge (the old forms used
    # the member pages' quotes, which priced for the signed-in admin's own
    # reader account); and a subscription's page lists its choices from
    # the set-up (the old ones listed each site's own details).
    class SubscriptionsController < ::Admin::ResourceController
      include RadiantReader::AdminPages
      include SubscriptionForms
      helper RadiantMembershipManager::MembershipHelper, RadiantMembershipManager::SubscriptionsHelper

      model_class Subscription

      before_action :load_reader, only: %i[new create quote_new cancel]
      before_action :load_subscription, only: %i[show edit update renew cancel quote_upgrade print print_renewal]

      def index
        @list = AdminSubscriptions.list(Subscription.includes(:reader, :order).to_a, page: params[:page])
        @subscriptions = @list[:subscriptions]
      end

      def show; end

      def new
        outcome = AdminSubscriptions.new_form(@reader.subscriptions.includes(:order).map(&:to_rule), on: today, choices: form_choices)
        return redirect_to(edit_admin_subscription_path(outcome.subscription.id)) if outcome.redirect

        show_form(outcome, admin_reader_subscriptions_path(@reader))
      end

      def renew
        show_form(AdminSubscriptions.renew(@subscription.to_rule), admin_reader_subscriptions_path(@reader))
      end

      def edit
        outcome = AdminSubscriptions.edit(@subscription.to_rule, on: today)
        return go(outcome) if outcome.redirect

        show_form(outcome, admin_subscription_path(@subscription), upgrading: true)
      end

      def create
        form = posted_form
        draft, refused = priced { pricing.quote(@reader, form, products:) }
        outcome = AdminSubscriptions.create(form, draft:, errors: MemberSubscriptions.errors(form, refused:))
        return show_form(outcome, admin_reader_subscriptions_path(@reader)) if outcome.render

        go(outcome, save(outcome.order))
      end

      def update
        form = posted_form
        draft, refused = @subscription.paid? ? priced { pricing.upgrade_quote(@reader, @subscription, form, on: today, products:) } : []
        outcome = AdminSubscriptions.update(@subscription.to_rule, form, upgrade: draft, errors: MemberSubscriptions.errors(form, refused:))
        return show_form(outcome, admin_subscription_path(@subscription), upgrading: true) if outcome.render

        go(outcome, outcome.order && save(outcome.order))
      end

      def cancel
        outcome = AdminSubscriptions.cancel(@subscription.to_rule, on: today)
        @subscription.cancel!(outcome.cancel.last) if outcome.cancel
        go(outcome)
      end

      # The printable subscription form, and the renewal form for the year
      # after the subscription ends, priced afresh.
      def print
        @order = @subscription.order
        render "radiant_membership_manager/subscriptions/print", layout: false
      end

      def print_renewal
        form = AdminSubscriptions.print_renewal(@subscription.to_rule).form
        @subscription = subscription_for(form)
        @order = Order.new(subscription: @subscription)
        @order.lines_from(pricing.quote(@reader, form).lines)
        render "radiant_membership_manager/subscriptions/print", layout: false
      end

      # The batches of renewal forms to post, by postcode, for subscriptions
      # ending on the date chosen (the end of this year or of last).
      def batches_to_print
        @dates = AdminSubscriptions.batch_dates(today)
        @expiring_on = expiring_on
        @batches = AdminSubscriptions.batches(batch_readers.values.map(&:first), expiring_on: @expiring_on, on: today,
                                                                                 placeholder: placeholder)
      end

      # One batch's renewal forms, for the year after each subscription
      # ends.
      def print_batch
        readers = batch_readers
        @pages = AdminSubscriptions.batch(readers.values.map(&:first), postcode: params[:postcode].to_s, expiring_on:, on: today,
                                                                       placeholder:).map do |batch_reader, form|
          @reader = readers[batch_reader.id].last
          subscription = subscription_for(form)
          order = Order.new(subscription:)
          order.lines_from(pricing.quote(@reader, form).lines)
          [subscription, order]
        end
        render layout: false
      end

      # The forms' live quotes, for the reader the subscription is for.
      def quote_new
        form = posted_form
        render json: MemberSubscriptions.quote(pricing.quote(@reader, form, products:), form, surcharge: Pricing::NO_SURCHARGE)
      rescue PriceCalculator::InvalidChoice => e
        render json: { error: e.message }, status: :unprocessable_entity
      end

      def quote_upgrade
        form = posted_form
        price = pricing.quote(@reader, form, products:)
        upgrade = pricing.upgrade_quote(@reader, @subscription, form, on: today, products:)
        render json: MemberSubscriptions.quote_upgrade(price, upgrade, form, surcharge: Pricing::NO_SURCHARGE)
      rescue PriceCalculator::InvalidChoice => e
        render json: { error: e.message }, status: :unprocessable_entity
      end

      # The "Re-apply subscription groups" button (ReapplyGroups): every
      # reader's subscription groups taken away and, with an active
      # subscription, given back, and the non-renewed members group
      # rebuilt, answered with the log as plain text, as before. Saved all
      # or nothing. Needs the members group setting and a subscription that
      # has been paid for, as the button does: without any, it would only
      # take out members put in their groups by hand (Dean, 24 December
      # 2026).
      def reapply_subscription_groups
        organisation = pricing.organisation
        return head(:not_found) unless organisation.members_group_id && Subscription.any_paid?

        result = ReapplyGroups.new(organisation:, groups: pricing.tree,
                                   magazine_group_ids: pricing.magazine&.magazine_group_ids || [])
                              .call(ReportData.members(on: today, magazine: pricing.magazine), on: today)
        RadiantReader::Reader.transaction do
          RadiantReader::Reader.where(id: result.group_ids.keys).find_each do |reader|
            ids = result.group_ids.fetch(reader.id)
            reader.group_ids = ids unless reader.group_ids.sort == ids.sort
          end
        end
        render plain: result.log
      end

      private

      def model_name = "Subscription"
      def form_reader = @reader

      # As before, a new subscription needs a reader.
      def load_reader
        return @reader = RadiantReader::Reader.find(params[:reader_id]) if params[:reader_id]

        flash[:error] = "reader_id required"
        redirect_to admin_readers_path
      end

      def load_subscription
        @subscription = Subscription.find(params[:id])
        @reader ||= @subscription.reader
      end

      def expiring_on
        date(params[:expiring_on]) || Date.new(today.year, 12, 31)
      end

      def placeholder = ->(email) { RadiantMembershipManager.organisation.placeholder_email?(email) }

      # The readers with a subscription ending on the date, with all their
      # subscriptions: id => [BatchReader, reader].
      def batch_readers
        # The forms go to whoever pays (Paying).
        payers = Paying.payers(expiring_on + 1)
        RadiantReader::Reader.where(id: Subscription.expiring_on(expiring_on).select(:reader_id))
                             .includes(subscriptions: :order).to_h do |reader|
          asked = payers[reader.id] || reader
          [reader.id, [AdminSubscriptions::BatchReader.new(id: reader.id, postcode: asked.postcode, email: asked.email,
                                                           disallow_renewal_mails: asked.disallow_renewal_mails,
                                                           subscriptions: reader.subscriptions.map(&:to_rule)), reader]]
        end
      end

      def show_form(outcome, action_path, upgrading: false)
        @action_path = action_path
        @upgrading = upgrading
        @admin_form = true
        @quote_url = upgrading ? quote_upgrade_admin_subscription_path(@subscription) : quote_new_admin_reader_subscriptions_path(@reader)
        @subscription = subscription_for(outcome.form)
        outcome.errors.each { |attribute, message| @subscription.errors.add(attribute, message) }
        render "radiant_membership_manager/subscriptions/#{outcome.render}",
               status: outcome.errors.any? ? :unprocessable_entity : :ok
      end

      def go(outcome, saved = nil)
        flash[:error] = outcome.error if outcome.error
        case outcome.redirect
        when :order then redirect_to edit_admin_order_path(saved.last), status: :see_other
        when :show then redirect_to admin_subscription_path(outcome.subscription.id), status: :see_other
        when :back then redirect_back_or_to admin_subscription_path(@subscription), status: :see_other
        else redirect_to admin_subscriptions_path, status: :see_other
        end
      end
    end
  end
end
