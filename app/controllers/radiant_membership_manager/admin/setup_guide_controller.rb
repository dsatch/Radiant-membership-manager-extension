module RadiantMembershipManager
  module Admin
    # The guided setup's pages (SetupGuide): a question to a page, then the
    # list of what would be made. Administrators only, as the steps are.
    class SetupGuideController < ::ApplicationController
      include RadiantReader::AdminPages
      helper SetupHelper, SetupGuideHelper

      before_action { @guide = SetupGuide.new }
      before_action :find_question, only: %i[show update]

      # The beginning, or where they'd got to.
      def start = redirect_to(admin_setup_guide_question_path(@guide.started? ? @guide.next_to_do : "organisation"))

      def show
        redirect_to admin_setup_guide_question_path(@guide.next_to_do) unless @guide.reached?(@question)
      end

      # Every button keeps what was typed. Only Next needs it to be right.
      def update
        @guide.save(@question, params) unless @question == "check"
        to = params[:go].to_s
        if to == "back" then to = @guide.before(@question)
        elsif !SetupGuide::QUESTIONS.key?(to)
          @problems = @guide.problems(@question)
          return render(:show, status: :unprocessable_entity) if @problems.any?

          to = @guide.after(@question)
        end
        to = @guide.next_to_do unless @guide.reached?(to)
        redirect_to admin_setup_guide_question_path(to), status: :see_other
      end

      def create
        return redirect_to(admin_setup_guide_question_path(@guide.next_to_do), status: :see_other) unless @guide.next_to_do == "check"

        made = @guide.new_levels.size
        @problems = @guide.nothing_to_do? ? [] : @guide.create!
        if @problems.any?
          @guide = SetupGuide.new
          @question = "check"
          return render(:show, status: :unprocessable_entity)
        end

        flash[:notice] = gt("created", count: made)
        redirect_to admin_setup_index_path, status: :see_other
      end

      def forget
        @guide.forget!
        redirect_to admin_setup_guide_path, status: :see_other
      end

      # For the page boxes, as <option>s.
      def pages
        found = SetupGuide.pages(params[:q])
        render html: helpers.safe_join(found.map { |path, titles| helpers.tag.option(titles, value: path) }), layout: false
      end

      private

      def gt(key, **) = t("radiant_membership_manager.admin.setup_guide.#{key}", **)

      def find_question
        @question = SetupGuide::QUESTIONS.keys.find { _1 == params[:id] } or raise ActiveRecord::RecordNotFound
      end
    end
  end
end
