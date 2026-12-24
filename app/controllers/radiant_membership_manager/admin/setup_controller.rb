module RadiantMembershipManager
  module Admin
    # The setup wizard's pages (SetupWizard): the checklist, and a page for
    # each step, saved all or nothing. Administrators only, as the reader's
    # settings page is.
    class SetupController < ::ApplicationController
      include RadiantReader::AdminPages
      helper ::Admin::ConfigurationHelper, SettingsHelper, SetupHelper

      before_action { @config = {} }
      before_action :find_step, only: %i[show update]

      def index = @wizard = SetupWizard.new

      def show = prepare

      def update
        ActiveRecord::Base.transaction do
          SetupWizard.keep_closed!
          @errors = save_settings + save_step
          raise ActiveRecord::Rollback if @errors.any?
        end
        # Radiant's copy of the settings isn't undone with the database.
        ::Radiant::Config.initialize_cache
        if @errors.any?
          flash.now[:error] = st("not_saved")
          prepare
          return render(:show, status: :unprocessable_entity)
        end

        flash[:notice] = st("saved", step: st("steps.#{@step}.name"))
        redirect_to params[:stay] ? admin_setup_path(@step) : admin_setup_path(SetupWizard::STEPS[SetupWizard::STEPS.index(@step) + 1]), status: :see_other
      end

      # The last step: only once nothing's missing.
      def open
        if SetupWizard.new.ready?
          ::Radiant::Config["reader.allow_registration?"] = "true"
          flash[:notice] = st("open.opened")
        else
          flash[:error] = st("open.not_ready")
        end
        redirect_to admin_setup_path("open"), status: :see_other
      end

      def test_email
        function = SetupEmails::FUNCTIONS.find { _1 == params[:function] } or raise ActiveRecord::RecordNotFound
        begin
          sent = SetupEmails.send_test(function, current_user)
          flash[sent ? :notice : :error] = sent ? st("emails.test_sent", email: current_user.email) : st("emails.not_written")
        rescue StandardError => e
          logger.warn "Setup's test email failed: #{e.class}: #{e.message}"
          flash[:error] = st("emails.test_failed", reason: e.message.truncate(200))
        end
        redirect_to admin_setup_path("emails"), status: :see_other
      end

      private

      def st(key, **) = t("radiant_membership_manager.admin.setup.#{key}", **)

      def find_step
        @step = SetupWizard::STEPS.find { _1 == params[:id] } or raise ActiveRecord::RecordNotFound
        raise ActiveRecord::RecordNotFound if action_name == "update" && @step == "open"
      end

      # What the step's page shows; what was posted, if it wasn't saved.
      def prepare
        @wizard = SetupWizard.new
        case @step
        when "groups" then @groups ||= SetupGroups.new
        when "prices" then @prices ||= SetupPrices.new
        when "emails" then @emails ||= SetupEmails.new
        when "officers" then @officers ||= SetupOfficers.new
        end
        @setup_tables = @prices&.tables
      end

      # The step's own settings, each checked as the settings page would.
      def save_settings
        posted = params[:config].respond_to?(:to_unsafe_h) ? params[:config].to_unsafe_h : {}
        errors = posted.slice(*SetupWizard.new.keys(@step)).filter_map do |key, value|
          @config[key] = ::Radiant::Config.find_or_initialize_by(key:)
          @config[key].value = value
          nil
        rescue ActiveRecord::RecordInvalid
          "#{t("config.#{key}")} #{@config[key].errors[:value].to_sentence}"
        rescue ::Radiant::Config::ConfigError => e
          "#{t("config.#{key}")}: #{e.message}"
        end
        fill_in_from_organisation if @step == "organisation" && errors.empty?
        errors
      end

      # What the emails need from what's just been given, where it's blank.
      def fill_in_from_organisation
        organisation = RadiantMembershipManager.organisation
        host = organisation.website && URI(organisation.website).then { |uri| uri.port == uri.default_port ? uri.host : "#{uri.host}:#{uri.port}" }
        { "site.host" => host, "site.name" => organisation.name, "email.name" => organisation.name,
          "email.address" => organisation.sender_email }.each do |key, value|
          ::Radiant::Config[key] = value if value && ::Radiant::Config[key].blank?
        end
      end

      def save_step
        form = case @step
               when "groups" then @groups = SetupGroups.new(params)
               when "prices" then @prices = SetupPrices.new(params)
               when "emails" then @emails = SetupEmails.new(params[:messages])
               when "officers" then @officers = SetupOfficers.new(params[:officers])
               end
        form.nil? || form.save ? [] : form.errors
      end
    end
  end
end
