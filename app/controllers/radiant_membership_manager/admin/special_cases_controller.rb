module RadiantMembershipManager
  module Admin
    # Readers → Special cases: the organisation's special cases (SpecialCase),
    # and the wizard that adds and changes them. For administrators.
    class SpecialCasesController < ::ApplicationController
      include RadiantReader::AdminPages
      helper SpecialCasesHelper

      rescue_from(ActiveRecord::RecordNotFound) { redirect_to admin_special_cases_path, alert: st("gone") }

      def index
        @cases = SpecialCase.ordered.includes(:payer, reader_special_cases: %i[reader payer]).to_a
        @unmatched = OldSpecialCases.unmatched
        @base_charges = SpecialCase.base_charges.to_a
      end

      # The wizard's first page, or its questions about a case, or about a
      # code typed on readers.
      def wizard
        @wizard = if params[:id] then SpecialCaseWizard.change(SpecialCase.find(params[:id]))
                  elsif params[:code].present? then SpecialCaseWizard.for_code(params[:code].to_s)
                  else SpecialCaseWizard.new
                  end
      end

      # Each page after that. Its form isn't Turbo's, which would want a
      # redirect.
      def answer
        @wizard = SpecialCaseWizard.new(params[:carried])
        if params[:go] == "save" && @wizard.question == "check"
          if @wizard.save!
            flash[:notice] = st("saved", names: @wizard.cases.map { _1["name"] }.to_sentence)
            return redirect_to(admin_special_cases_path, status: :see_other)
          end
        else
          @wizard.answer(params, params[:go])
        end
        render :wizard, status: @wizard.problems.any? ? :unprocessable_entity : :ok
      rescue JSON::ParserError
        redirect_to wizard_admin_special_cases_path, status: :see_other
      end

      # Readers to choose a payer from, as the box is typed in (Paying).
      def payers
        render json: Paying.search(params[:q]).map { { value: Paying.label(_1), about: [_1.organisation, _1.email].compact_blank.uniq.join(", ") } }
      end

      # Stops offering a case for other readers, or offers it again.
      def offer
        special_case = SpecialCase.find(params[:id])
        special_case.update!(active: params[:active] == "1")
        flash[:notice] = st(special_case.active ? "offered_again" : "stopped", name: special_case.name)
        redirect_to admin_special_cases_path, status: :see_other
      end

      def destroy
        special_case = SpecialCase.find(params[:id])
        if special_case.destroy then flash[:notice] = st("deleted", name: special_case.name)
        else flash[:error] = st("still_used", name: special_case.name)
        end
        redirect_to admin_special_cases_path, status: :see_other
      end

      private

      def st(key, **) = t("radiant_membership_manager.admin.special_cases.#{key}", **)
    end
  end
end
