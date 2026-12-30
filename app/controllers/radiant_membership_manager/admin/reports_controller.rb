module RadiantMembershipManager
  module Admin
    # The admin reports page and its CSV downloads, at the old addresses
    # (AdminReports). Ported from Admin::ReportsController, with the rules
    # in Payments, Allocations, Members, RenewalOptouts, MagazineDeliveries,
    # Expiries, MissingAddresses, PastMembers and NewsletterSelection, ported earlier.
    # Administrators only, as the other membership admin pages are (the
    # old one let designers in). A report the settings don't allow isn't
    # found.
    class ReportsController < ::Admin::ResourceController
      include RadiantReader::AdminPages

      model_class Order
      before_action :check_offered, except: :index

      def index
        @offered = AdminReports.offered(organisation)
        @magazine_name = organisation[:"magazine.name"]
        return unless organisation.main_group?

        @main_group_counts = AdminReports.main_group_counts(Subscription.active(today).order(:id).pluck(:main_group_id), pricing.tree)
      end

      def payments = download(Payments.new(organisation:)) { _1.csv(ReportData.paid_orders.map { |o| ReportData.payment(o) }) }
      def allocations = download(Allocations.new(organisation:)) { _1.csv(ReportData.paid_orders.map { |o| ReportData.allocation(o) }) }
      def members = download(members_report(Members)) { _1.csv(ReportData.members(on: today), on: today) }

      def members_w_subscription_renewal_optout
        download(members_report(RenewalOptouts)) { _1.csv(ReportData.members(on: today), on: today) }
      end

      def deliveries = download(MagazineDeliveries.new(organisation:)) { _1.csv(ReportData.subscriptions, on: today) }
      def expiries = download(Expiries.new(organisation:)) { _1.csv(ReportData.subscriptions, on: today) }

      def past_members_no_subscription
        download(PastMembers.new(organisation:, groups: pricing.tree)) { _1.csv(ReportData.members(on: today)) }
      end

      def members_without_address
        download(MissingAddresses.new(organisation:, groups: pricing.tree)) { _1.csv(ReportData.members(on: today), on: today) }
      end

      def national_newsletter_members_selection
        download(NewsletterSelection.new(organisation:)) { _1.csv(ReportData.readers) }
      end

      private

      def model_name = "Report"
      def today = Date.current
      def pricing = @pricing ||= Pricing.new
      def organisation = pricing.organisation

      def check_offered
        head :not_found unless AdminReports.offered?(organisation, action_name)
      end

      def members_report(klass)
        klass.new(organisation:, magazine_group_ids: pricing.magazine&.magazine_group_ids || [], groups: pricing.tree,
                  special_cases: SpecialCase.ordered.pluck(:name, :id).to_h)
      end

      def download(report)
        send_data yield(report), filename: report.filename(on: today), type: "text/csv"
      end
    end
  end
end
