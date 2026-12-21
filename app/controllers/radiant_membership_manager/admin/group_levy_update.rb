module RadiantMembershipManager
  module Admin
    # Saving a reader group's edit page also saves its levy (GroupLevy),
    # all or nothing: a refused levy saves nothing, and the page comes back
    # with the problem.
    module GroupLevyUpdate
      def update
        @group_levy = GroupLevy.new(model)
        if @group_levy.offered? && params[:subscription_group]
          @group_levy.assign(params.require(:subscription_group).permit(*GroupLevy::FIELDS))
          if @group_levy.errors.any?
            model.assign_attributes(permitted_resource_params)
            flash.now[:error] = "Levy #{@group_levy.errors.to_sentence}"
            return render(:edit, status: :unprocessable_entity)
          end
        end

        ActiveRecord::Base.transaction do
          @group_levy.save! if @group_levy.offered?
          super
        end
      end
    end
  end
end
