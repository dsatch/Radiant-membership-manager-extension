module RadiantMembershipManager
  # Paying for an order online, through the chosen payment provider
  # (OnlinePayments), at the old addresses: make_payment sends the member
  # to the provider, payment_finished is where the provider sends them
  # back, and show_payment_info is the order's direct-credit details.
  # Ported from OrdersController (Specialty Timbers' production branch;
  # NZFFA's at bf0b6f3 is the same).
  #
  # Changed, and reported: a reader can only pay or see their own orders
  # (make_payment took any order's id); an order is paid only once, and
  # only for its amount (OnlinePayments.outcome); and the provider's
  # background notice (payment_notification) pays it too, if the member
  # never comes back.
  class OrdersController < RadiantReader::ApplicationController
    helper RadiantMembershipManager::MembershipHelper
    helper RadiantMembershipManager::SubscriptionsHelper

    skip_before_action :require_reader, only: %i[payment_finished payment_notification]
    # The provider posts its notice from its own server.
    skip_forgery_protection only: :payment_notification
    before_action :find_own_order, only: %i[make_payment show_payment_info]

    def make_payment
      return redirect_to(show_payment_info_order_path(@order)) unless RadiantMembershipManager.organisation.take_payments?

      start = OnlinePayments.start_order(@order.id, amount: @order.amount, return_url: payment_finished_orders_url,
                                                    notification_url: payment_notification_orders_url)
      redirect_to start.url, allow_other_host: true
    rescue OnlinePayments::NotAvailable
      redirect_to show_payment_info_order_path(@order)
    end

    def show_payment_info
      @subscription = @order.subscription
      @reader = @subscription.reader
    end

    def payment_finished
      @outcome = settle
      case @outcome
      when :pay, :already_paid then render :success
      when :wrong_amount then render :wrong_amount
      else render :failure
      end
    rescue OnlinePayments::NotAvailable, ActiveRecord::RecordNotFound
      head :not_found
    end

    def payment_notification
      settle
      head :ok
    rescue OnlinePayments::NotAvailable, ActiveRecord::RecordNotFound
      head :not_found
    end

    private

    def pricing = @pricing ||= Pricing.new
    helper_method :pricing

    # The reader's order to pay (their own, or a member's they pay for), for
    # paying and for its payment details; anyone else is
    # sent back with a message.
    def find_own_order
      @order = Order.find(params[:id])
      return if OrderPayment.may_view_payment?(order_reader_id: @order.bill_to&.id, reader_id: current_reader.id)

      flash[:error] = mt("orders.not_yours")
      redirect_back_or_to subscriptions_path
    end

    # What the provider says, for the order it names: paid, already paid,
    # not paid or the wrong amount. Paying marks the order paid online,
    # puts the reader in the subscription's groups and tells the office,
    # as before. Locked, so the member's return and the provider's notice
    # can't both pay it.
    def settle
      id, result = OnlinePayments.order_result(params.to_unsafe_h)
      raise ActiveRecord::RecordNotFound unless id

      @order = Order.find(id)
      @subscription = @order.subscription
      outcome = @order.with_lock do
        outcome = OnlinePayments.outcome(result, order_amount: @order.amount, already_paid: @order.paid?)
        @order.paid!(OrderPayment::ONLINE, pricing:) if outcome == :pay
        outcome
      end
      if outcome == :pay
        @subscription.reload
        tell_office
      elsif outcome == :wrong_amount
        Rails.logger.error("Order #{@order.id}: paid #{result.amount} online, but the order is #{@order.amount}; not marked paid")
      end
      outcome
    end

    def tell_office
      reader = @subscription.reader
      kind = OrderPayment.online_notice(paid_orders: Order.joins(:subscription).where(subscriptions: { reader_id: reader.id })
                                                         .where.not(paid_on: nil).count)
      notice = PaymentNotice.new(organisation: pricing.organisation, kind:, name: reader.name,
                                 membership_id: reader.member_number, address: reader.postal_address.to_s)
      MembershipMailer.notice(notice).deliver_now
    end

    def mt(key, **values) = helpers.mt(key, **values)
  end
end
