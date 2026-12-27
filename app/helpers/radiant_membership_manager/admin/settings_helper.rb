module RadiantMembershipManager
  module Admin
    # The membership settings on the reader's settings page: Radiant's own
    # fields (edit_config, show_config), with a box of several lines for
    # the settings that take one item per line, which Radiant would show
    # as a one-line box, and each setting's description under it.
    module SettingsHelper
      def membership_setting(key) = Organisation::SETTINGS.find { _1.key == key }

      def membership_section_heading(section)
        return Accounting.current.name if section == :accounts

        t("radiant_membership_manager.admin.settings.sections.#{section}")
      end

      def edit_membership_config(key)
        setting = membership_setting(key)
        edit_described(key, setting.description, multiline: Settings::MULTILINE.include?(setting.type), default: setting.default)
      end

      def show_membership_config(key) = show_own_config(key, multiline: Settings::MULTILINE.include?(membership_setting(key).type))

      # The settings of the payment providers installed, which are their
      # own (OnlinePayments.register).
      def payment_provider_settings = OnlinePayments.providers.values.flat_map(&:settings)

      # Another extension's own setting, a payment provider's or the
      # accounting system's, described by its definition's notes.
      def edit_own_config(key, multiline: false) = edit_described(key, ::Radiant::Config.definition_for(key).notes, multiline:)

      # A multi-line value shown a line at a time.
      def show_own_config(key, multiline: false)
        return show_config(key) unless multiline

        lines = Radiant::Config[key].to_s.lines.map(&:strip).reject(&:empty?)
        safe_join([content_tag(:label, t("config.#{key}").titlecase), content_tag(:span, safe_join(lines, tag.br))])
      end

      private

      def edit_described(key, description, multiline:, default: nil)
        field = if multiline
                  domkey = key.gsub(/\W/, "_")
                  value = Radiant::Config.find_by(key:)&.value || default
                  safe_join([content_tag(:label, t("config.#{key}").titlecase, for: domkey),
                             text_area_tag("config[#{key}]", value, class: "textarea", id: domkey, rows: 4)])
                else
                  edit_config(key)
                end
        safe_join([field, content_tag(:span, description, class: "desc")])
      end
    end
  end
end
