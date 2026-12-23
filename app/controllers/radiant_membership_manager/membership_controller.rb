module RadiantMembershipManager
  # The registration, details and update pages (MembershipPages), at the
  # old addresses. They're reader pages, in the reader.layout setting's
  # layout; the details and update pages need a signed-in reader. Asked for
  # by script, a page comes without the layout, as before.
  class MembershipController < RadiantReader::ApplicationController
    helper RadiantMembershipManager::MembershipHelper, RadiantMembershipManager::SubscriptionsHelper

    skip_before_action :require_reader, only: :register
    before_action :require_reader, only: %i[details update]

    before_action :require_open_registration, only: :register

    layout -> { false if request.xhr? }

    def details
      @reader = current_reader
      @details = MembershipPages.details(@reader.attributes, organisation:)
      @subscription = Subscription.active_subscription_for(@reader)
      @invoices = Subscription.active_anytime.where(reader_id: @reader.id).order(:id)
    end

    def register
      @reader = RadiantReader::Reader.new
      attributes = posted_attributes
      @reader.assign_attributes(attributes) if attributes
      errors = attributes && !@reader.valid? ? @reader.errors.to_a : []
      carry_out MembershipPages.register(posted, signed_in: !current_reader.nil?, secretary: current_reader&.secretary? || false,
                                                 organisation:, choices:, errors:, ticked:,
                                                 next_for_secretary: posted && current_reader && RadiantMembershipManager.next_for_secretary(current_reader))
    end

    def update
      @reader = current_reader
      attributes = posted_attributes
      @reader.assign_attributes(attributes) if attributes
      errors = attributes && !@reader.valid? ? @reader.errors.to_a : []
      carry_out MembershipPages.update(posted, group_ids: @reader.group_ids, choices:, errors:, ticked:)
    end

    private

    def require_open_registration
      return if OpenToPublic.registration?(secretary: current_reader&.secretary? || false)

      expires_now
      render :closed, status: :forbidden
    end

    def organisation = RadiantMembershipManager.organisation
    def choices = @choices ||= NewsletterChoices.new(organisation:)
    def pricing = @pricing ||= Pricing.new
    helper_method :choices, :pricing

    def posted = (params[:reader].respond_to?(:to_unsafe_h) ? params[:reader].to_unsafe_h : nil)
    def posted_attributes = posted && MembershipPages.attributes(posted)

    # The newsletter boxes ticked on the form.
    def ticked
      keys = NewsletterChoices::FORMS.values.flatten.uniq
      Array(params[:newsletter_boxes]).filter_map { |key| keys.find { _1.to_s == key.to_s } }
    end

    def carry_out(outcome)
      return render(outcome.render) if outcome.render

      if outcome.attributes
        @reader.assign_attributes(outcome.attributes)
        @reader.group_ids = outcome.group_ids if outcome.group_ids
        @reader.activated_at = Time.current if outcome.activate # without the welcome messages, as before
        @reader.save!
        @reader.send_activation_message if outcome.send_activation
      end
      flash[:notice] = outcome.notice if outcome.notice
      redirect_to outcome.redirect
    end
  end
end
