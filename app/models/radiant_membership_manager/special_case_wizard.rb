module RadiantMembershipManager
  # The wizard that adds special cases and changes them (Readers → Special
  # cases): where to start from, five questions about each, then a list of
  # what would be saved. The usual cases come filled in, so ticking some
  # goes straight to the list, where each answer can be changed.
  #
  # Nothing is stored until the end. Each page carries the answers to the
  # next, and they're all checked again before saving.
  class SpecialCaseWizard
    QUESTIONS = %w[name free payer note detail].freeze
    USUAL = %w[life group_life magazine direct_debit paid_by_another order_number].freeze
    PAID_BY = %w[self each same].freeze
    TEXTS = %w[name description code note detail_label payer].freeze
    MOST = 20

    attr_reader :cases, :at, :question, :charges, :problems

    # carried: the last page's answers, as JSON.
    def initialize(carried = nil)
      saved = carried.present? ? JSON.parse(carried) : {}
      raise JSON::ParserError, "not the wizard's answers" unless saved.is_a?(Hash)

      @cases = Array(saved["cases"]).grep(Hash).first(MOST).map { tidy(_1) }
      @at = saved["at"].to_i.clamp(0, [cases.size - 1, 0].max)
      @question = [*QUESTIONS, "start", "check"].include?(saved["question"]) ? saved["question"] : "start"
      @question = "start" if cases.empty?
      @charges = Array(saved["charges"]).map(&:to_s) & unmarked_charges.map(&:key)
      @problems = []
    end

    def self.change(record)
      new.tap { |wizard| wizard.start_with(record) }
    end

    # Adding a case for a code typed on readers before.
    def self.for_code(code)
      new.tap { |wizard| wizard.start_with(SpecialCase.new(code:)) }
    end

    def start_with(record)
      @cases = [tidy("id" => record.id, "seen" => record.updated_at&.iso8601(6), "name" => record.name, "description" => record.description,
                     "code" => record.code, "free" => record.free, "payer" => Paying.label(record.payer),
                     "paid_by" => (record.payer ? "same" : "each" if record.paid_by_another), "note" => record.note, "detail" => record.detail_label ? "yes" : "no",
                     "detail_label" => record.detail_label, "print_detail" => record.print_detail)]
      @at, @question = 0, "name"
    end

    def carried = { cases:, at:, question:, charges: }.to_json
    def current = cases[at]
    def changing? = cases.one? && !current["id"].nil?
    # Whether every question about this one has been answered already.
    def listed? = current && current["listed"]

    # The usual cases this organisation could use and hasn't got.
    def usual
      there = SpecialCase.pluck(:name).map(&:downcase) + cases.map { _1["name"].downcase }
      USUAL.select { |key| used?(key) }.reject { |key| there.include?(text(key, :name).downcase) }
    end

    def used?(key)
      case key
      when "group_life" then organisation.main_group?
      when "magazine" then organisation.magazine?
      else true
      end
    end

    # What can be free, leaving out what the organisation doesn't have.
    def can_be_free
      @can_be_free ||= SpecialCase::FREE.select do |free|
        case free
        when "free_levies" then organisation.members_group_id && SubscriptionGroupRecord.exists?
        when "free_magazine" then organisation.magazine?
        else true
        end
      end
    end

    # The charges the base subscription covers. If none are marked, the
    # wizard asks which.
    def base_charges = @base_charges ||= SpecialCase.base_charges.to_a
    def unmarked_charges = @unmarked_charges ||= base_charges.any? ? [] : LevelRecord.ordered.where(active: true).to_a
    def covered = base_charges.presence || unmarked_charges.select { charges.include?(_1.key) }

    # Keeps this page's answers and goes on: "next", "back", "check",
    # "add", or "change-0-note" and "leave-0" from the list.
    def answer(posted, go)
      keep(posted)
      go = go.to_s
      if (change = go.match(/\Achange-(\d{1,2})-(#{QUESTIONS.join('|')})\z/)) && cases[change[1].to_i]
        @at, @question = change[1].to_i, change[2]
      elsif (leave = go.match(/\Aleave-(\d{1,2})\z/)) && question == "check" && cases.size > 1
        cases.delete_at(leave[1].to_i)
        @at = 0
      elsif go == "add" then @question = "start"
      elsif go == "back" then back
      else forward(go)
      end
    end

    # Saves them all, or nothing. Whether it did.
    def save!
      @problems = everything_wrong
      return false if problems.any?

      SpecialCase.transaction do
        cases.each { |answers| store(answers) }
        LevelRecord.where(key: charges).update_all(waived_for_life_members: true) if charges_wanted?
      end
      true
    rescue ActiveRecord::RecordInvalid => e
      @problems = ["#{e.record.name}: #{e.record.errors.full_messages.to_sentence}"]
      false
    rescue ActiveRecord::RecordNotFound, ActiveRecord::StaleObjectError
      @problems = [t("problems.changed_since")]
      false
    end

    def readers_count(answers) = answers["id"] ? ReaderSpecialCase.where(special_case_id: answers["id"]).count : 0
    # How many readers have a new code typed on them, who'd get the case.
    def readers_with_code(answers)
      return 0 if answers["code"].blank? || SpecialCase.find_by(id: answers["id"])&.code == answers["code"]

      OldSpecialCases.readers(answers["code"]).size
    end

    def charges_wanted? = charges.any? && cases.any? { _1["free"].include?("free_subscription") }

    private

    def organisation = @organisation ||= RadiantMembershipManager.organisation
    def t(key, **) = I18n.t("radiant_membership_manager.admin.special_cases.#{key}", **)
    def text(key, field) = t("usual.#{key}.#{field}", default: "", name: organisation.name, group: organisation.main_group_label)

    def tidy(answers)
      TEXTS.to_h { [_1, answers[_1].to_s.gsub("\r\n", "\n").strip] }.merge(
        "id" => answers["id"]&.to_i, "seen" => answers["seen"]&.to_s, "free" => Array(answers["free"]).map(&:to_s) & SpecialCase::FREE,
        "paid_by" => PAID_BY.include?(answers["paid_by"]) ? answers["paid_by"] : "self",
        "detail" => answers["detail"] == "yes" ? "yes" : "no", "print_detail" => [true, "1"].include?(answers["print_detail"]),
        "listed" => answers["listed"] == true
      )
    end

    def from_usual(key)
      free = { "life" => SpecialCase::FREE, "group_life" => SpecialCase::FREE, "magazine" => ["free_magazine"] }.fetch(key, [])
      label = text(key, :detail_label)
      tidy("name" => text(key, :name), "description" => text(key, :description), "free" => free & can_be_free, "note" => text(key, :note),
           "paid_by" => ("each" if key == "paid_by_another"),
           "detail" => label.present? ? "yes" : "no", "detail_label" => label, "print_detail" => label.present?, "listed" => true)
    end

    def keep(posted)
      case question
      when "start" then @chosen = Array(posted[:choose]).map(&:to_s)
      when "check" then nil
      else
        given = posted[:answers].respond_to?(:permit) ? posted[:answers].permit(*TEXTS, :paid_by, :detail, :print_detail, free: []).to_h : {}
        asked = { "name" => %w[name description code], "free" => %w[free], "payer" => %w[paid_by payer], "note" => %w[note], "detail" => %w[detail detail_label print_detail] }.fetch(question)
        given = asked.to_h { [_1, given[_1]] }
        given.delete("code") if question == "name" && given["code"].nil?
        cases[at] = tidy(current.merge(given))
        @charges = Array(posted[:charges]).map(&:to_s) & unmarked_charges.map(&:key) if question == "free" && posted[:charges_asked]
      end
    end

    def back
      if question == "start" then @question = "check" if cases.any?
      elsif question == "check" then @at, @question = cases.size - 1, QUESTIONS.last
      elsif question == QUESTIONS.first
        # Leaving a new one's first question leaves it out.
        cases.delete_at(at) unless listed? || current["id"]
        @at = 0
        @question = cases.any? && !changing? ? "check" : "start"
      else @question = QUESTIONS[QUESTIONS.index(question) - 1]
      end
    end

    def forward(go)
      return begin_with_chosen if question == "start"
      return if question == "check"

      @problems = wrong(current, question)
      return if problems.any?

      last = question == QUESTIONS.last
      current["listed"] = true if last
      @question = last || (go == "check" && listed?) ? "check" : QUESTIONS[QUESTIONS.index(question) + 1]
    end

    def begin_with_chosen
      chosen = usual & @chosen
      own = @chosen.include?("own")
      return @problems = [t("problems.choose")] if chosen.empty? && !own
      return @problems = [t("problems.most", count: MOST)] if cases.size + chosen.size + (own ? 1 : 0) > MOST

      cases.concat(chosen.map { from_usual(_1) })
      @charges = unmarked_charges.map(&:key) if charges.empty? && cases.any? { _1["free"].include?("free_subscription") }
      cases << tidy({}) if own
      @at, @question = own ? [cases.size - 1, "name"] : [0, "check"]
    end

    def wrong(answers, asked)
      case asked
      when "name" then name_problems(answers)
      when "free"
        needs = answers["free"].include?("free_subscription") && base_charges.empty? && unmarked_charges.any? && charges.empty?
        needs ? [t("problems.charges")] : []
      when "payer"
        return [] unless answers["paid_by"] == "same"
        return [t("problems.payer")] if answers["payer"].blank?

        Paying.find(answers["payer"]) ? [] : [t("reader.payer_not_found", payer: answers["payer"])]
      when "detail" then answers["detail"] == "yes" && answers["detail_label"].blank? ? [t("problems.detail_label")] : []
      else []
      end
    end

    def name_problems(answers)
      others = SpecialCase.where.not(id: answers["id"])
      name, code = answers.values_at("name", "code")
      twice = ->(field) { answers[field].present? && cases.many? { _1[field].casecmp?(answers[field]) } }
      [(t("problems.name") if name.blank?),
       (t("problems.long") if name.length > 100 || answers["description"].length > 255),
       (t("problems.name_there", name:) if name.present? && (twice["name"] || others.pluck(:name).any? { _1.casecmp?(name) })),
       (t("problems.code") if code.match?(/\s/) || code.length > 50),
       (t("problems.code_there", code:) if code.present? && (twice["code"] || others.exists?(code:)))].compact
    end

    def everything_wrong
      cases.flat_map do |answers|
        found = QUESTIONS.flat_map { wrong(answers, _1) }
        cases.one? ? found : found.map { "#{answers['name'].presence || t('unnamed_new')}: #{_1}" }
      end
    end

    def store(answers)
      record = answers["id"] ? SpecialCase.lock.find(answers["id"]) : SpecialCase.new
      raise ActiveRecord::StaleObjectError.new(record, "update") if record.persisted? && record.updated_at.iso8601(6) != answers["seen"]

      label = answers["detail_label"] if answers["detail"] == "yes"
      record.paid_by_another = answers["paid_by"] != "self"
      record.payer = (Paying.find(answers["payer"]) if answers["paid_by"] == "same")
      record.update!(answers.slice("name", "description", "code", "note").merge(SpecialCase::FREE.to_h { [_1, answers["free"].include?(_1)] })
                            .merge("detail_label" => label, "print_detail" => label ? answers["print_detail"] : false))
    end
  end
end
