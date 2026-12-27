module RadiantMembershipManager
  module Admin
    # The Setup page (Readers → Setup): the guided setup's beginning, what's
    # still missing (SetupChecks), test emails, the groups' first
    # secretaries, and opening registration. Administrators only, as the
    # reader's settings page is.
    class SetupController < ::ApplicationController
      include RadiantReader::AdminPages
      helper SetupHelper

      def index = prepare

      # Only once nothing's missing.
      def open
        opened = SetupChecks.new.open!
        flash[opened ? :notice : :error] = st(opened ? "open.opened" : "open.not_ready")
        redirect_to admin_setup_index_path, status: :see_other
      end

      def secretaries
        ActiveRecord::Base.transaction do
          @officers = SetupOfficers.new(params[:secretaries])
          raise ActiveRecord::Rollback unless @officers.save
        end
        if @officers.errors.any?
          prepare
          return render(:index, status: :unprocessable_entity)
        end

        flash[:notice] = st("officers.saved")
        redirect_to admin_setup_index_path, status: :see_other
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
        redirect_to admin_setup_index_path, status: :see_other
      end

      private

      def st(key, **) = t("radiant_membership_manager.admin.setup.#{key}", **)

      def prepare
        @guide = SetupGuide.new
        @checks = SetupChecks.new(@guide)
        @officers ||= SetupOfficers.new
      end
    end
  end
end
