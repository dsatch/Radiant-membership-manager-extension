module RadiantMembershipManager
  module Admin
    # Saves the special cases ticked on a reader's admin page with the
    # reader (SpecialCaseTicks).
    module ReaderSpecialCases
      def create = with_special_cases { super }
      def update = with_special_cases { super }

      # Not someone who pays for others (Paying): Radiant doesn't say why a
      # record wasn't deleted.
      def destroy
        return super unless Paying.needed?(model)

        flash[:error] = t("radiant_membership_manager.admin.special_cases.payer.still_pays", name: model.name)
        redirect_to edit_admin_reader_path(model), status: :see_other
      end

      private

      def with_special_cases
        posted = params[:special_cases]
        if posted.respond_to?(:permit!)
          answers = posted.keys.grep(/\A\d+\z/).filter_map { |id| [id, posted[id].permit(:held, :detail, :ends_on, :payer)] if posted[id].respond_to?(:permit) }.to_h
          model.special_case_ticks = SpecialCaseTicks.new(model, answers)
        end
        yield
      end
    end
  end
end
