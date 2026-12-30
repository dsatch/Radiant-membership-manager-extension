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
      # legend: a question of its own, where the page has more than one.
      def guide_choices(name, values, now: @guide[name], legend: nil, **options)
        cards = values.map do |value|
          note = gt("choices.#{name}.#{value}.note", default: "")
          tag.label(class: "choice") do
            safe_join([radio_button_tag(name, value, now == value, id: "guide_#{name}_#{value}", **options),
                       tag.span(safe_join([gt("choices.#{name}.#{value}.label", **guide_words), (tag.small(note) if note.present?)]))])
          end
        end
        tag.fieldset(safe_join([legend ? tag.legend(legend) : tag.legend(guide_title, class: "hidden_legend"), *cards]), class: "choices")
      end

      # A box that lists pages as their title is typed.
      def guide_page_box(name)
        guide_box(name, list: "guide_#{name}_pages", autocomplete: "off", data: { action: "input->setup-guide#findPages" }) +
          tag.datalist(id: "guide_#{name}_pages")
      end

      # The question without its kind's number, and the number.
      def guide_base = @question.split("-").first
      def guide_kind = RadiantMembershipManager::SetupGuideGroups.split(@question)&.last

      # What a kind of group's questions can say: its name, and one of them.
      def guide_words
        return { magazine: @guide["magazine_name"] } if @question == "tiers"

        guide_kind ? { many: @guide.groups.many(guide_kind), one: @guide.groups.one(guide_kind) } : {}
      end

      def guide_help
        return gt("help.check_nothing") if @question == "check" && @guide.nothing_to_do?
        return gt("help.levels_there") if @question == "levels" && @guide.offered.any?
        return gt("help.groups_there") if @question == "groups" && @guide.groups.there?
        return gt("help.names_there") if guide_base == "names" && @guide.groups.there_already?(guide_kind)
        return gt("help.groups_by_staff") if @question == "groups" && !@guide.groups.chosen_by_members?

        return gt(@guide.details.tiers_priced? ? "help.tiers_alone" : "help.tiers_flat") if @question == "tiers" && @guide.details.flat?

        gt("help.#{guide_base}", default: "", **guide_words)
      end

      def guide_yes_no(name, value, legend, first: false, **options)
        tag.div(tag.fieldset(safe_join([tag.legend(legend), *%w[yes no].map do |answer|
          note = gt("choices.#{name}.#{answer}", default: "", **guide_words)
          tag.label(safe_join([radio_button_tag(name, answer, value == answer, id: "guide_#{name}_#{answer}", **options),
                               tag.span(safe_join([gt("choices.#{answer}"), (tag.small(note) if note.present?)]))]), class: "choice")
        end]), class: "choices"), class: ("more" unless first))
      end

      def guide_title
        return gt("titles.word_more") if guide_base == "word" && guide_kind.positive?
        return gt("titles.names_there", **guide_words) if guide_base == "names" && @guide.groups.there_already?(guide_kind)
        return gt("titles.groups_there") if @question == "groups" && @guide.groups.there?
        return gt("titles.levels_one") if @question == "levels" && !@guide.several?
        return gt("titles.levels_there") if @question == "levels" && @guide.offered.any?

        return gt("titles.extra_there") if @question == "extra" && @guide.charged.any?

        gt("titles.#{guide_base}", **guide_words)
      end

      # A new group in the list at the end.
      def guide_group_line(row, i)
        levy = @guide.price(row["levy"]) if @guide.groups.chosen_by_members?
        home = case row["home"]
               when "use" then gt("check.home_use", path: row["path"])
               when "same" then gt("check.home_same", group: @guide.groups.page_row(row)["name"])
               else guide_home(row, i)
               end
        [row["name"], (gt("check.levy", amount: guide_money(levy)) if levy&.positive?), home].compact.join(", ")
      end

      # Where a group's home page would be.
      def guide_home(row, i)
        case row["home"]
        when "make" then gt("check.home_make_#{@guide.groups.private_home?(i) ? "private" : "public"}")
        when "use" then row["path"]
        when "same" then gt("check.same_as", group: @guide.groups.page_row(row)["name"])
        else gt("check.home_none")
        end
      end

      # What would change about a group that's there, each with what it is now.
      def guide_group_changes(row, i)
        group = @guide.groups.group(row)
        levy = RadiantMembershipManager::SubscriptionGroupRecord.find_by(group_id: group.id)
        changes = @guide.groups.row_changes(row).map do |field, value|
          case field
          when "home" then ["home", guide_home(row, i), group.homepage&.path || gt("check.home_none")]
          when "levy" then ["levy", guide_money(value), levy ? guide_money(levy.annual_levy) : gt("check.blank")]
          when "code" then ["code", value, levy&.current_account_code]
          else [field, value, group[field]]
          end
        end
        guide_changes(group.name, changes)
      end

      # A group that would be let into the private pages it shares.
      def guide_opening(opening)
        name = opening.row["name"]
        opening.link_only? ? gt("check.link", name:, page: opening.shared) : gt("check.opens", name:, pages: opening.titles.to_sentence)
      end

      # One that would be left out of them.
      def guide_keeping_out(opening)
        name = opening.row["name"]
        opening.link_only? ? gt("check.no_link", name:, page: opening.shared) : gt("check.kept_out", name:, pages: opening.titles.to_sentence)
      end

      def guide_level_changes(level, new)
        guide_changes(level.name, new.map do |field, value|
          next ["price", guide_money(value), (guide_money(level[field]) if level[field])] if %i[annual_price price_per_copy].include?(field)

          [field == :current_account_code ? "code" : field, value, level[field]]
        end)
      end

      # "Juniors: name Under 12s (now: Juniors), yearly levy …"
      def guide_changes(name, changes)
        "#{name}: " + changes.map { |field, now, was| "#{gt("check.fields.#{field}")} #{gt("check.was", now: now.presence || gt("check.blank"), was: was.presence || gt("check.blank"))}" }.join(", ")
      end

      def guide_money(amount) = "#{RadiantMembershipManager.organisation.currency} #{format('%.2f', amount)}"

      # What someone reading the list needs to know about a changed setting.
      def guide_change(key, value)
        was = ::Radiant::Config[key].to_s
        shown = ->(v) { %w[true false].include?(v) ? gt(v == "true" ? "check.on" : "check.off") : RadiantMembershipManager::Settings.choice_name(key, v).lines.map(&:strip).join(", ") }
        now = value.blank? ? gt("check.blank") : shown[value]
        was.blank? || @guide.offered.empty? ? now : gt("check.was", now:, was: shown[was])
      end
    end
  end
end
