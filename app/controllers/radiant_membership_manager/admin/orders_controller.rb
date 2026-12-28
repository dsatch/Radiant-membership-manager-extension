module RadiantMembershipManager
  module Admin
    # The admin order pages (AdminOrders), at the old addresses: the list
    # (every order, or a reader's with ?reader_id=), an order's page,
    # editing it (its payment and lines) and deleting it. Ported from
    # Admin::OrdersController (the same on both sites), with what Dean
    # decided on 21 December 2026: administrators only, as the reader's
    # admin pages are; and no new-order page, as orders come from
    # subscriptions (the old one failed from the list's button and, given
    # a subscription, saved an order with no lines).
    #
    # Fix (form errors): a refused order is shown again with its errors;
    # the old page ignored them and said "Order updated".
    class OrdersController < ::Admin::ResourceController
      include RadiantReader::AdminPages
      helper RadiantMembershipManager::MembershipHelper, RadiantMembershipManager::SubscriptionsHelper

      model_class Order
      before_action :load_order, only: %i[show edit update destroy]

      def index
        orders = Order.includes(:payer, subscription: :reader)
        orders = orders.where(subscription_id: Subscription.where(reader_id: params[:reader_id]).select(:id)) if params[:reader_id]
        @orders = orders.to_a
      end

      def show; end

      def edit
        AdminOrders::BLANK_LINES.times { @order.order_lines.build }
      end

      def update
        was_paid = @order.paid?
        @order.assign_attributes(order_params)
        unless @order.save
          AdminOrders::BLANK_LINES.times { @order.order_lines.build }
          return render(:edit, status: :unprocessable_entity)
        end

        pricing = Pricing.new
        receipt = @order.donation_receipt(pricing)
        AdminOrders.after_save(created: false, paid: @order.paid?, was_paid:, paid_on_param: params.dig(:order, :paid_on),
                               receipt_due: !receipt.nil?).each do |action|
          case action
          when :donation_receipt then MembershipMailer.donation_receipt(receipt).deliver_now
          when :apply_groups then @order.subscription&.apply_groups!(pricing)
          end
        end
        # The tick box beside the paid date.
        emailed = !was_paid && params[:email_receipt] == "1" && @order.email_receipt
        flash[:notice] = emailed ? t("radiant_membership_manager.admin.orders.receipt_emailed", email: @order.bill_to.email) : "Order updated"
        redirect_to admin_order_path(@order), status: :see_other
      end

      # Deletes the order and its subscription, as before; an order paid
      # online can't be deleted.
      def destroy
        if @order.destroy
          flash[:notice] = "Order #{@order.id} deleted"
        else
          flash[:error] = @order.errors.full_messages.to_sentence
        end
        redirect_back_or_to admin_orders_path, status: :see_other
      end

      private

      def model_name = "Order"

      # For the level's name on an order's page.
      def pricing = @pricing ||= Pricing.new
      helper_method :pricing

      def load_order = @order = Order.find(params[:id])

      def order_params
        params.require(:order).permit(:payment_method, :paid_on, :details,
                                      order_lines_attributes: %i[id kind particular amount])
      end
    end
  end
end
