module RadiantMembershipManager
  # The special cases ticked on a reader's admin page, saved with the
  # reader: all of it, or nothing if a date is wrong.
  class SpecialCaseTicks
    Row = Struct.new(:special_case, :held, :detail, :ends_on, :was, keyword_init: true)

    # posted: the page's answers by special case id, or nil when it's opened.
    def initialize(reader, posted = nil)
      @reader = reader
      @posted = posted
    end

    # A case that's stopped is only shown on a reader who has it.
    def rows
      @rows ||= begin
        have = @reader.new_record? ? {} : ReaderSpecialCase.where(reader_id: @reader.id).index_by(&:special_case_id)
        SpecialCase.ordered.select { _1.active || have[_1.id] }.map do |special_case|
          was = have[special_case.id]
          # A case added since the page was opened isn't in its answers.
          given = @posted && @posted[special_case.id.to_s]
          if given
            Row.new(special_case:, was:, held: given[:held] == "1", detail: given[:detail].to_s.strip, ends_on: given[:ends_on].to_s.strip)
          else
            Row.new(special_case:, was:, held: !was.nil?, detail: was&.detail.to_s, ends_on: was&.ends_on.to_s)
          end
        end
      end
    end

    def errors
      rows.select(&:held).flat_map do |row|
        [(t("bad_date", name: row.special_case.name) if row.ends_on.present? && date(row).nil?),
         (t("long", label: row.special_case.detail_label || row.special_case.name) if row.detail.length > 255)].compact
      end
    end

    def save!
      return unless @posted

      rows.each do |row|
        next row.was&.destroy! unless row.held

        tick = row.was || ReaderSpecialCase.new(reader_id: @reader.id, special_case: row.special_case)
        tick.detail = row.detail if row.special_case.detail_label
        tick.update!(ends_on: date(row))
      end
      @reader.reader_special_cases.reset
    end

    # The codes typed on them before that no case has.
    def old_codes = @reader.special_cases.to_s.split - SpecialCase.where.not(code: nil).pluck(:code)

    private

    def date(row)
      Date.iso8601(row.ends_on) if row.ends_on.match?(/\A\d{4}-\d{2}-\d{2}\z/)
    rescue Date::Error
      nil
    end

    def t(key, **) = I18n.t("radiant_membership_manager.admin.special_cases.reader.#{key}", **)
  end
end
