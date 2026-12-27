module RadiantMembershipManager
  module Admin
    # Saves the special cases ticked on a reader's admin page with the
    # reader (SpecialCaseTicks).
    module ReaderSpecialCases
      def create = with_special_cases { super }
      def update = with_special_cases { super }

      private

      def with_special_cases
        posted = params[:special_cases]
        if posted.respond_to?(:permit!)
          answers = posted.keys.grep(/\A\d+\z/).filter_map { |id| [id, posted[id].permit(:held, :detail, :ends_on)] if posted[id].respond_to?(:permit) }.to_h
          model.special_case_ticks = SpecialCaseTicks.new(model, answers)
        end
        yield
      end
    end
  end
end
