module RadiantMembershipManager
  module Admin
    # The Xero page (Readers → Xero), with what NZFFA's three Xero pages
    # had, as Dean decided on 21 December 2026: the connection's status,
    # with a link to sign in to Xero when it isn't working; the orders
    # still to send, and a button to send them; and the payment syncs, with
    # a button to run one, each with its own page. Also Xero's sign-in
    # callback, at a new address (XeroApi::CALLBACK_PATH), and finding a
    # reader's Xero contact from their edit page. Ported from
    # Admin::XeroController, Admin::Xero::OrdersController and
    # Admin::Xero::PaymentsController (the same on both sites).
    # Administrators only, as before.
    #
    # Fixes: sending orders and running a sync are buttons (they were
    # links, which a browser or crawler could follow); a failed sign-in or
    # sync says so, where the old pages showed an error page; and the
    # sign-in checks Xero sent back the request it was given (state).
    class XeroController < ::Admin::ResourceController
      include RadiantReader::AdminPages
      helper RadiantMembershipManager::SubscriptionsHelper

      model_class XeroSync

      def index
        @configured = XeroApi.configured?
        @status = Xero::Sync.status(active: @configured && api.active?, auth_url: (connect_admin_xero_index_path if @configured))
        @unsynced_orders = invoicing.unsynced_orders
        @xero_syncs = XeroSync.includes(:xero_order_syncs).to_a
      end

      def show
        @xero_sync = XeroSync.find(params[:id])
      end

      # Off to Xero to sign in, carrying a value to check on the way back.
      def connect
        session[:xero_state] = SecureRandom.hex(24)
        redirect_to api(state: session[:xero_state]).authorization_url, allow_other_host: true
      end

      def callback
        state = session.delete(:xero_state)
        if params[:error].present? || state.blank?
          flash[:error] = xt("sign_in_failed", reason: params[:error_description].presence || params[:error].presence || xt("no_state"))
        else
          api(state:).connect!(params.permit(:code, :state).to_h)
          flash[:notice] = xt("connected")
        end
        redirect_to admin_xero_index_path
      rescue XeroApi::Error => e
        flash[:error] = xt("sign_in_failed", reason: e.message)
        redirect_to admin_xero_index_path
      end

      # Sends the orders still to send (the orders page's button).
      def send_orders
        kind, message = invoicing.send_unsynced
        flash[kind] = message
        redirect_to admin_xero_index_path
      end

      # Runs a payment sync now, as the weekly task does.
      def sync_payments
        sync = invoicing.sync_payments
        flash[:notice] = xt("synced", count: sync.xero_order_syncs.size)
        redirect_to admin_xero_path(sync)
      rescue XeroApi::Error => e
        flash[:error] = xt("sync_failed", reason: e.message)
        redirect_to admin_xero_index_path
      end

      # The reader's Xero contact, found or made (the reader page's
      # "Fetch from Xero.." link).
      def reader_contact
        reader = RadiantReader::Reader.find(params[:reader_id])
        if api.active?
          invoicing.contact_id_for(reader)
          flash[:notice] = xt("contact_found")
          redirect_to edit_admin_reader_path(reader)
        else
          flash[:error] = Xero::Sync::NO_CONNECTION
          redirect_to admin_xero_index_path
        end
      rescue XeroApi::Error => e
        flash[:error] = xt("contact_failed", reason: e.message)
        redirect_to edit_admin_reader_path(reader)
      end

      private

      def api(state: nil) = @api ||= XeroApi.new(redirect_uri: "#{request.base_url}#{XeroApi::CALLBACK_PATH}", state:)
      def invoicing = @invoicing ||= XeroInvoicing.new(api:)
      def xt(key, **opts) = t("radiant_membership_manager.admin.xero.#{key}", **opts)
    end
  end
end
