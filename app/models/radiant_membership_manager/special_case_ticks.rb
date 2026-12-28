module RadiantMembershipManager
  # The special cases ticked on a reader's admin page, saved with the
  # reader: all of it, or nothing if a date is wrong.
  class SpecialCaseTicks
    Row = Struct.new(:special_case, :held, :detail, :ends_on, :payer, :was, keyword_init: true)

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
            Row.new(special_case:, was:, held: given[:held] == "1", detail: given[:detail].to_s.strip, ends_on: given[:ends_on].to_s.strip,
                    payer: given[:payer].to_s.strip)
          else
            Row.new(special_case:, was:, held: !was.nil?, detail: was&.detail.to_s, ends_on: was&.ends_on.to_s,
                    payer: Paying.label(was&.payer).to_s)
          end
        end
      end
    end

    def errors
      rows.select(&:held).flat_map do |row|
        [(t("bad_date", name: row.special_case.name) if row.ends_on.present? && date(row).nil?),
         (t("long", label: row.special_case.detail_label || row.special_case.name) if row.detail.length > 255),
         payer_error(row)].compact
      end
    end

    def save!
      return unless @posted

      rows.each do |row|
        next row.was&.destroy! unless row.held

        tick = row.was || ReaderSpecialCase.new(reader_id: @reader.id, special_case: row.special_case)
        tick.detail = row.detail if row.special_case.detail_label
        tick.payer = Paying.find(row.payer) if asks_payer?(row)
        tick.update!(ends_on: date(row))
      end
      @reader.reader_special_cases.reset
    end

    # Whether the case has its payer chosen for each reader.
    def asks_payer?(row) = row.special_case.paid_by_another && row.special_case.payer.nil?

    # The members they pay for.
    def members_paid_for = @reader.new_record? ? [] : Paying.members_of(@reader)

    # The codes typed on them before that no case has.
    def old_codes = @reader.special_cases.to_s.split - SpecialCase.where.not(code: nil).pluck(:code)

    private

    # One given for an old code has nobody chosen yet, and the reader's page
    # can still be saved.
    def payer_error(row)
      return unless asks_payer?(row)

      payer = Paying.find(row.payer)
      if row.payer.blank? then t("payer_wanted", name: row.special_case.name) unless row.was && row.was.payer.nil?
      elsif payer.nil? then t("payer_not_found", payer: row.payer)
      elsif payer.id == @reader.id then t("payer_self", name: row.special_case.name)
      end
    end

    def date(row)
      Date.iso8601(row.ends_on) if row.ends_on.match?(/\A\d{4}-\d{2}-\d{2}\z/)
    rescue Date::Error
      nil
    end

    def t(key, **) = I18n.t("radiant_membership_manager.admin.special_cases.reader.#{key}", **)
  end
end
