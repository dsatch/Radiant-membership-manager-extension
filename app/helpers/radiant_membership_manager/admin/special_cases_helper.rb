module RadiantMembershipManager
  module Admin
    # The special cases' pages, and their boxes on a reader's page.
    module SpecialCasesHelper
      def sct(key, **) = t("radiant_membership_manager.admin.special_cases.#{key}", **)

      # "the base subscription and the magazine", or "nothing".
      def special_case_free(free)
        free.any? ? free.map { sct("free.#{free_key(_1)}", group: RadiantMembershipManager.organisation.main_group_label) }.to_sentence : sct("free.nothing")
      end

      # The levies' wording depends on whether there are main groups.
      def free_key(free) = free == "free_levies" && !RadiantMembershipManager.organisation.main_group? ? "free_all_levies" : free

      # Which charges the base subscription covers, by name.
      def special_case_charges(charges) = charges.map(&:name).to_sentence
    end
  end
end
