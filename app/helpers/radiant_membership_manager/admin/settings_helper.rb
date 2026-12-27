module RadiantMembershipManager
  module Admin
    # The membership settings on the reader's settings page: Radiant's own
    # fields (edit_config, show_config), with a box of several lines for
    # the settings that take one item per line, which Radiant would show
    # as a one-line box, and each setting's description under it.
    module SettingsHelper
      def membership_setting(key) = Organisation::SETTINGS.find { _1.key == key }

      def membership_section_heading(section) = t("radiant_membership_manager.admin.settings.sections.#{section}")

      def edit_membership_config(key)
        setting = membership_setting(key)
        field = if Settings::MULTILINE.include?(setting.type)
                  domkey = key.gsub(/\W/, "_")
                  value = Radiant::Config.find_by(key:)&.value || setting.default
                  safe_join([content_tag(:label, t("config.#{key}").titlecase, for: domkey),
                             text_area_tag("config[#{key}]", value, class: "textarea", id: domkey, rows: 4)])
                else
                  edit_config(key)
                end
        safe_join([field, content_tag(:span, setting.description, class: "desc")])
      end

      # The settings of the payment providers installed, which are their
      # own (OnlinePayments.register).
      def payment_provider_settings = OnlinePayments.providers.values.flat_map(&:settings)

      def edit_provider_config(key)
        safe_join([edit_config(key), content_tag(:span, ::Radiant::Config.definition_for(key).notes, class: "desc")])
      end

      # A multi-line value shown a line at a time.
      def show_membership_config(key)
        setting = membership_setting(key)
        return show_config(key) unless Settings::MULTILINE.include?(setting.type)

        lines = Radiant::Config[key].to_s.lines.map(&:strip).reject(&:empty?)
        safe_join([content_tag(:label, t("config.#{key}").titlecase), content_tag(:span, safe_join(lines, tag.br))])
      end
    end
  end
end
