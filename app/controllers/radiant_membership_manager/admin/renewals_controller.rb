module RadiantMembershipManager
  module Admin
    # Renewing members for a year (Renewals), from the buttons on Readers →
    # Subscriptions, where the organisation takes no payments on its
    # website (Dean, 26 December 2026). The page says who, before anything
    # is sent or made. Administrators only.
    class RenewalsController < ::ApplicationController
      include RadiantReader::AdminPages
      helper RadiantMembershipManager::MembershipHelper

      before_action :payments_off, :load_renewals

      def show
        @everyone = params[:everyone].present?
        @to_print = @renewals.invoices_to_print
      end

      def email = done(@renewals.email, "emailed")
      def renew = done(@renewals.renew, "renewed")

      private

      def payments_off
        redirect_to admin_subscriptions_path if RadiantMembershipManager.organisation.take_payments?
      end

      def load_renewals
        year = params[:year].to_i
        raise ActiveRecord::RecordNotFound unless Renewals.years.include?(year)

        @renewals = Renewals.new(year)
      end

      def done(result, key)
        rt = ->(name, **opts) { t("radiant_membership_manager.admin.renewals.#{name}", **opts) }
        flash[:notice] = rt[key, count: result.done.size, year: @renewals.year]
        problems = { "failed" => result.failed.map(&:first), "not_emailed" => result.not_emailed }
                   .filter_map { |name, readers| rt[name, names: readers.map(&:name).to_sentence] if readers.any? }
        flash[:error] = problems.join(" ") if problems.any?
        redirect_to admin_renewals_path(year: @renewals.year, everyone: (1 if key == "renewed")), status: :see_other
      end
    end
  end
end
