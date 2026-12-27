module RadiantMembershipManager
  # The codes staff typed on readers before special cases were records,
  # separated by spaces (readers.special_cases), and the settings that said
  # what they meant.
  module OldSpecialCases
    module_function

    SETTINGS = { cases: "membership.special_cases", notes: "membership.print_notes", life: "membership.pricing.life_member_codes",
                 main_levy: "membership.pricing.main_group_levy_waived_codes", levies: "membership.pricing.group_levies_waived_codes",
                 magazine: "membership.pricing.complimentary_magazine_codes",
                 magazine_for_life: "membership.magazine.free_for_life_members?" }.freeze

    # Reader id => the codes typed on them.
    def typed
      RadiantReader::Reader.unscoped.where.not(special_cases: [nil, ""]).pluck(:id, :special_cases).to_h { |id, codes| [id, codes.split.uniq] }
    end

    def readers(code) = typed.select { |_, codes| codes.include?(code) }.keys

    # The codes on readers that no case has, with how many readers each is on.
    def unmatched
      typed.values.flatten.tally.except(*SpecialCase.where.not(code: nil).pluck(:code)).sort_by { |code, count| [-count, code] }.to_h
    end

    # Makes a case of each code the settings named, meaning what it did, then
    # removes the settings. Gives the cases made.
    def move_settings!(rows = Settings::ConfigRow)
      SpecialCase.reset_column_information
      ReaderSpecialCase.reset_column_information
      SpecialCase.transaction do
        values = rows.where(key: SETTINGS.values).pluck(:key, :value).to_h
        made = cases(values, main_group: rows.find_by(key: "membership.features.main_group?")&.value == "true").map do |attributes|
          SpecialCase.find_by(code: attributes[:code]) || SpecialCase.create!(attributes)
        end
        rows.where(key: SETTINGS.values).delete_all
        made
      end
    end

    # The settings' codes as cases' attributes. A life member had the base
    # subscription and the main group's levy free, and the magazine unless
    # that was turned off.
    def cases(values, main_group:)
      value = ->(name) { values[SETTINGS.fetch(name)].to_s }
      pairs = ->(text) { text.lines.map { |line| line.split("=", 2).map(&:strip) }.select { |pair| pair.size == 2 && pair.none?(&:empty?) } }
      names = pairs.(value[:cases]).to_h(&:reverse)
      notes = pairs.(value[:notes]).to_h
      life, main_levy, levies, magazine = %i[life main_levy levies magazine].map { value[_1].split }
      magazine |= life unless value[:magazine_for_life] == "false"
      free_levies = main_group ? main_levy | life : levies
      [*names.keys, *notes.keys, *life, *free_levies, *magazine].uniq.map do |code|
        { name: names[code] || I18n.t("radiant_membership_manager.admin.special_cases.unnamed", code:), code:, note: notes[code],
          free_subscription: life.include?(code), free_levies: free_levies.include?(code), free_magazine: magazine.include?(code) }
      end
    end
  end
end
