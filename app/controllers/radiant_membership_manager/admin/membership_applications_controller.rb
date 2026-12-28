module RadiantMembershipManager
  module Admin
    # Applications to join (Readers → Applications; Dean, 26 December
    # 2026): those to decide, those decided, and each one's page, where
    # it's approved or declined. Administrators only.
    class MembershipApplicationsController < ::ApplicationController
      include RadiantReader::AdminPages
      helper RadiantMembershipManager::MembershipHelper, RadiantMembershipManager::SubscriptionsHelper

      DECIDED = 100 # the latest decided, listed below those waiting

      before_action :load_application, only: %i[show approve decline]
      helper_method :pricing, :price, :runs_to

      def index
        @pending = MembershipApplication.pending.includes(:reader).to_a
        @decided = MembershipApplication.decided.includes(:reader, :decided_by).limit(DECIDED).to_a
      end

      def show; end

      def approve
        amount = posted_amount
        return refuse(at("amount_wrong")) if amount == :wrong

        level = params[:level].presence || @application.level
        subscription = @application.approve!(by: current_user, level:, amount:)
        return already_decided unless @application.approved? && @application.saved_change_to_approved?

        tell { MembershipMailer.application_approved(@application, subscription) }
        payer = subscription.order.payer if subscription && !subscription.paid?
        flash[:error] = [flash[:error], at("payer_not_emailed", name: payer.name)].compact.join(" ") if payer && !Paying.email_invoice(subscription)
        flash[:notice] = at(subscription.nil? || !subscription.paid? ? "approved" : "now_member", name: @application.reader.name)
        redirect_to admin_membership_applications_path, status: :see_other
      rescue PriceCalculator::InvalidChoice => e
        refuse(at("cannot_price", reason: e.message))
      end

      def decline
        return already_decided unless @application.decline!(by: current_user, reason: params[:decline_reason].to_s.strip)

        tell { MembershipMailer.application_declined(@application) }
        flash[:notice] = at("declined", name: @application.reader.name)
        redirect_to admin_membership_applications_path, status: :see_other
      end

      private

      def load_application = @application = MembershipApplication.find(params[:id])
      def pricing = @pricing ||= Pricing.new

      # What they'd be charged for a level, or nil if the prices don't say.
      def price(level)
        Enrolment.new(@application.reader, pricing:).price(level:)
      rescue PriceCalculator::InvalidChoice
        nil
      end

      def runs_to(level)
        Enrolment.new(@application.reader, pricing:).expires_on(level:)
      rescue PriceCalculator::InvalidChoice
        nil
      end

      # Blank is the level's price.
      def posted_amount
        value = params[:amount].to_s.delete("$, ")
        return if value.empty?

        value.match?(/\A\d+(\.\d{1,2})?\z/) ? BigDecimal(value) : :wrong
      end

      def refuse(message)
        flash.now[:error] = message
        render :show, status: :unprocessable_entity
      end

      def already_decided
        flash[:error] = at("already_decided")
        redirect_to admin_membership_application_path(@application), status: :see_other
      end

      def tell
        yield.deliver_now
      rescue StandardError => e
        Rails.logger.error "The email about application #{@application.id} failed: #{e.class}: #{e.message}"
        flash[:error] = at("not_emailed", email: @application.reader.email)
      end

      def at(key, **) = t("radiant_membership_manager.admin.applications.#{key}", **)
    end
  end
end
