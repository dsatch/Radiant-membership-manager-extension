module RadiantMembershipManager
  # Becoming a member, and renewing where the organisation takes no
  # payments on its website (Dean, 26 December 2026). What the form does
  # follows two settings:
  #
  # - New members need approval: it's an application, which administrators
  #   decide in Readers → Applications.
  # - Otherwise, with payments on the website, it only asks for an address
  #   the organisation needs, and goes on to the subscription form.
  # - Otherwise it makes the subscription: a member at once if it's free,
  #   and an invoice if it isn't.
  #
  # Someone further along is sent to where they've got to (Joining).
  class JoiningController < RadiantReader::ApplicationController
    include TokenSignIn
    helper RadiantMembershipManager::MembershipHelper, RadiantMembershipManager::SubscriptionsHelper,
           RadiantMembershipManager::ReaderLinksHelper

    ADDRESS_FIELDS = %i[post_organisation post_line1 post_line2 post_city post_province postcode post_country].freeze
    CONTACT_FIELDS = [:phone, :mobile, *ADDRESS_FIELDS].freeze

    # The emails' links go to these, and sign them in.
    skip_before_action :require_reader, only: %i[new renew]
    before_action :sign_in_from_token, only: %i[new renew]
    before_action :expires_now
    before_action :require_open
    before_action :may_join, only: %i[new create]
    before_action :may_renew, only: %i[renew renewed]
    helper_method :joining, :pricing, :applying?, :asks_level?

    def new
      @application = MembershipApplication.new
    end

    def create
      posted = params[:reader].respond_to?(:permit) ? params[:reader].permit(*CONTACT_FIELDS).to_h : {}
      @reader.assign_attributes(posted)
      @application = MembershipApplication.new(application_params.merge(reader: @reader))
      return render(:new, status: :unprocessable_entity) unless acceptable?

      applying? ? apply : join
    end

    def renew = render(:renew)

    # Renews for the year the page said, once, however often the button's
    # pressed, with the address if the page asked for one.
    def renewed
      if @reader.address_needed && joining.renewal_year.to_s == params[:year]
        @reader.assign_attributes(params[:reader].respond_to?(:permit) ? params[:reader].permit(*ADDRESS_FIELDS).to_h : {})
        return render(:renew, status: :unprocessable_entity) unless @reader.save
      end
      subscription = @reader.with_lock do
        now = Joining.new(@reader)
        Enrolment.new(@reader, pricing:).renew(now.renewable, year: now.renewal_year) if now.renewal_year.to_s == params[:year] && !now.renewed?
      end
      return redirect_to(account_path, status: :see_other) unless subscription

      if subscription.paid?
        flash[:notice] = mt("joining.renewed", until: l(subscription.expires_on, format: "%-d %B %Y"))
        redirect_to account_path, status: :see_other
      elsif (payer = subscription.order.payer)
        tell_payer(subscription, payer)
        redirect_to account_path, status: :see_other
      else
        send_email { MembershipMailer.invoice(subscription, renewal: true) }
        redirect_to print_subscriptions_path(id: subscription.id), status: :see_other
      end
    rescue PriceCalculator::InvalidChoice => e
      cannot_price(e)
    end

    private

    def organisation = RadiantMembershipManager.organisation
    def joining = @joining ||= Joining.new(current_reader)
    def pricing = @pricing ||= Pricing.new
    def account_path = RadiantReader::Engine.routes.url_helpers.reader_dashboard_path

    # Whether the form is an application, and whether it asks for a level.
    def applying? = organisation.approval? && joining.state == :apply
    def asks_level? = !organisation.take_payments? && pricing.levels.multiple_levels?

    # The rules, and for an application the reason.
    def asks_agreement? = applying? || !organisation.take_payments?

    def require_open = OpenToPublic.subscriptions? || render("radiant_membership_manager/subscriptions/closed", status: :forbidden)

    def may_join
      @reader = current_reader
      @reader.joining = true # so the form says what's needed
      case joining.state
      when :unconfirmed
        flash[:error] = mt("joining.confirm_first")
        redirect_to account_path
      when :member, :applied then redirect_to account_path
      when :renew then redirect_to renew_membership_path
      when :invoice
        return redirect_to(account_path) if joining.unpaid.order.payer

        redirect_to organisation.take_payments? ? subscriptions_path : print_subscriptions_path(id: joining.unpaid.id)
      else
        redirect_to new_subscription_path if !applying? && organisation.take_payments? && !joining.address_missing?
      end
    end

    def may_renew
      @reader = current_reader
      return redirect_to(renew_subscriptions_path) if organisation.take_payments?
      return redirect_to(join_path) unless joining.renewable
      return @reader.address_needed = joining.address_missing_to_renew? unless joining.renewed?

      flash[:notice] = mt("joining.already_renewed", year: joining.renewal_year) if joining.unpaid.nil?
      redirect_to joining.unpaid && !joining.unpaid.order.payer ? print_subscriptions_path(id: joining.unpaid.id) : account_path
    end

    def application_params
      posted = params[:membership_application].respond_to?(:permit) ? params[:membership_application].permit(:reason, :level, :agreed_to_rules).to_h : {}
      asks_level? ? posted : posted.except("level")
    end

    # The form's problems, with the application's among the reader's.
    def acceptable?
      @reader.valid?
      @application.valid?
      problems = @application.errors.reject { |error| error.attribute == :reason && !applying? }
      problems.reject! { |error| error.type == :rules } unless asks_agreement?
      problems.each { |error| @reader.errors.add(:base, error.attribute == :reason ? mt("joining.reason_needed") : error.message) }
      @reader.errors.add(:base, mt("joining.level_needed")) if asks_level? && !pricing.levels.offered_levels.map(&:key).include?(@application.level)
      @reader.errors.empty?
    end

    def apply
      @reader.with_new_details do
        @application.save! unless MembershipApplication.latest_for(@reader)&.pending?
      end
      if @application.persisted?
        send_email { MembershipMailer.notice(ApplicationNotice.for(@application)) }
        flash[:notice] = mt("joining.applied_notice")
      end
      redirect_to account_path, status: :see_other
    end

    def join
      return save_and_choose if organisation.take_payments?

      subscription = @reader.with_new_details do
        Enrolment.new(@reader, pricing:).join(level: @application.level) if %i[apply approved].include?(Joining.new(@reader).state)
      end
      if subscription&.paid?
        flash[:notice] = mt("joining.welcome")
      elsif (payer = subscription&.order&.payer)
        tell_payer(subscription, payer)
      elsif subscription
        send_email { MembershipMailer.invoice(subscription) }
        flash[:notice] = mt("joining.invoiced")
      end
      redirect_to account_path, status: :see_other
    rescue PriceCalculator::InvalidChoice => e
      cannot_price(e)
    end

    def save_and_choose
      @reader.save!
      redirect_to new_subscription_path, status: :see_other
    end

    # The organisation's prices don't work without something else chosen,
    # which only an administrator can do.
    def cannot_price(error)
      Rails.logger.error "Reader #{@reader.id} couldn't join or renew: #{error.message}"
      flash[:error] = mt("joining.cannot_price")
      redirect_to account_path, status: :see_other
    end

    # Somebody else pays (Paying), so the invoice goes to them.
    def tell_payer(subscription, payer)
      flash[:notice] = mt(Paying.email_invoice(subscription) ? "paying.invoice_sent" : "paying.invoice_made", payer: payer.name)
    end

    # An email that can't be sent doesn't lose what they've done.
    def send_email
      yield.deliver_now
    rescue StandardError => e
      Rails.logger.error "An email about reader #{@reader.id}'s membership failed: #{e.class}: #{e.message}"
    end

    def mt(key, **values) = helpers.mt(key, **values)
  end
end
