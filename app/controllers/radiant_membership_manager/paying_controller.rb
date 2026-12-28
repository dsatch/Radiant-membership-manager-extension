module RadiantMembershipManager
  # The subscriptions a reader pays for, for other people (Paying; Dean, 28
  # December 2026): their invoices, paying them, and renewing them for the
  # year with the same choices. The emails' links go here.
  class PayingController < RadiantReader::ApplicationController
    include TokenSignIn
    helper RadiantMembershipManager::MembershipHelper, RadiantMembershipManager::SubscriptionsHelper

    skip_before_action :require_reader, only: %i[index invoice]
    before_action :sign_in_from_token, only: %i[index invoice]
    before_action :expires_now
    helper_method :pricing

    # What's to renew: the member, the year, and the price, or nil if it
    # can't be worked out without other choices.
    Due = Data.define(:member, :year, :price)

    def index
      @orders = Paying.orders_of(current_reader).includes(:payer, subscription: :reader).reject { |order| order.reader.nil? }
      @due = OpenToPublic.subscriptions? ? due : []
    end

    def invoice
      @order = Paying.orders_of(current_reader).find(params[:id])
      @subscription = @order.subscription
      render "radiant_membership_manager/subscriptions/print", layout: false
    end

    # Once, for the year the page said, however often the button's pressed.
    def renew
      member = Paying.members_of(current_reader, Date.new(params[:year].to_i.clamp(2000, 9999))).find { _1.id == params[:member_id].to_i }
      raise ActiveRecord::RecordNotFound unless member && OpenToPublic.subscriptions?

      made = member.with_lock do
        joining = Joining.new(member)
        Enrolment.new(member, pricing:).renew(joining.renewable, year: joining.renewal_year) if joining.renewal_year.to_s == params[:year] && !joining.renewed?
      end
      flash[:notice] = helpers.mt(made&.paid? ? "paying.renewed_free" : "paying.renewed", name: member.name, year: params[:year]) if made
      redirect_to paying_path, status: :see_other
    rescue PriceCalculator::InvalidChoice
      flash[:error] = helpers.mt("joining.cannot_price")
      redirect_to paying_path, status: :see_other
    end

    private

    def pricing = @pricing ||= Pricing.new

    # Everyone they'd pay for in the year it's time to renew for.
    def due
      [Date.current.year, Date.current.year + 1].flat_map do |year|
        Paying.members_of(current_reader, Date.new(year)).filter_map do |member|
          joining = Joining.new(member)
          Due.new(member:, year:, price: price(member, joining.renewable, year)) if joining.renewal_year == year && !joining.renewed?
        end
      end
    end

    def price(member, subscription, year)
      Enrolment.new(member, pricing:).renewal_price(subscription, year:)
    rescue PriceCalculator::InvalidChoice
      nil
    end
  end
end
