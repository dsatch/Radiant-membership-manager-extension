module RadiantMembershipManager
  module Admin
    # The setup wizard's pages.
    module SetupHelper
      def st(key, **) = t("radiant_membership_manager.admin.setup.#{key}", **)

      # A setting's field: the membership ones with their explanation, the
      # reader's and Radiant's with the wizard's.
      def setup_field(key)
        return edit_membership_config(key) if membership_setting(key)

        safe_join([edit_config(key), content_tag(:span, st("about.#{key.tr('.', '_')}"), class: "desc")])
      end

      def setup_status(wizard, step)
        status = wizard.status(step)
        words = status == :to_do ? st("status.to_do", count: wizard.problems[step].size) : st("status.#{status}")
        content_tag(:strong, words, class: "setup_status #{status}")
      end

      def setup_money(amount) = "#{@wizard.organisation.currency} #{RadiantMembershipManager.amount(amount).to_s('F').then { |s| format('%.2f', s) }}"
    end
  end
end
