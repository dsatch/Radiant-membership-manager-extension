module RadiantMembershipManager
  module Admin
    # The guided setup's boxes and choices.
    module SetupGuideHelper
      def gt(key, **) = t("radiant_membership_manager.admin.setup_guide.#{key}", **)

      def guide_box(name, value = @guide[name], label: gt("fields.#{name}.label"), note: gt("fields.#{name}.note", default: ""), **options)
        id = "guide_#{name}"
        box = options.delete(:rows) ? text_area_tag(name, value, id:, rows: 3, **options) : text_field_tag(name, value, id:, **options)
        tag.div(safe_join([label_tag(id, label), (tag.span(note, class: "note", id: "#{id}_note") if note.present?), box]), class: "field")
      end

      # Radio buttons, each a card with its explanation.
      def guide_choices(name, values, **options)
        cards = values.map do |value|
          note = gt("choices.#{name}.#{value}.note", default: "")
          tag.label(class: "choice") do
            safe_join([radio_button_tag(name, value, @guide[name] == value, id: "guide_#{name}_#{value}", **options),
                       tag.span(safe_join([gt("choices.#{name}.#{value}.label"), (tag.small(note) if note.present?)]))])
          end
        end
        tag.fieldset(safe_join([tag.legend(guide_title, class: "hidden_legend"), *cards]), class: "choices")
      end

      # A box that lists pages as their title is typed.
      def guide_page_box(name)
        guide_box(name, list: "guide_#{name}_pages", autocomplete: "off", data: { setup_guide_target: "page", action: "input->setup-guide#findPages" }) +
          tag.datalist(id: "guide_#{name}_pages")
      end

      def guide_title
        return gt("titles.levels_one") if @question == "levels" && !@guide.several?
        return gt("titles.levels_more") if @question == "levels" && @guide.offered.any?

        gt("titles.#{@question}")
      end

      def guide_money(amount) = "#{RadiantMembershipManager.organisation.currency} #{format('%.2f', amount)}"

      # What someone reading the list needs to know about a changed setting.
      def guide_change(key, value)
        was = ::Radiant::Config[key].to_s
        shown = ->(v) { %w[true false].include?(v) ? gt(v == "true" ? "check.on" : "check.off") : v.lines.map(&:strip).join(", ") }
        now = value.blank? ? gt("check.blank") : shown[value]
        was.blank? || @guide.offered.empty? ? now : gt("check.was", now:, was: shown[was])
      end
    end
  end
end
