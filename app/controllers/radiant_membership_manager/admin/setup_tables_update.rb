module RadiantMembershipManager
  module Admin
    # Saving the reader settings page also saves the levels and tiers
    # tables (SetupTables), all or nothing: if a row or a setting is
    # refused, the page comes back with the problems and nothing is saved.
    module SetupTablesUpdate
      def update
        @setup_tables = SetupTables.new(params)
        if @setup_tables.errors.any?
          flash.now[:error] = "Configuration error: please check the membership tables"
          return render(:edit, status: :unprocessable_entity)
        end

        ActiveRecord::Base.transaction do
          @setup_tables.save!
          # Radiant's own update saves the settings, or does nothing
          # without them.
          params[:config] ? super : redirect_to(action: :show)
          raise ActiveRecord::Rollback if response.status == 422
        end
      end
    end
  end
end
