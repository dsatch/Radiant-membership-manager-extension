module RadiantMembershipManager
  # Somebody else paying for a member (Dean, 28 December 2026). A special
  # case can have a payer, who's a reader: the same one for everyone who has
  # it, or one chosen for each. The invoices are the payer's, and so are the
  # emails about them, the receipts and paying online. The membership, its
  # groups and the magazine are still the member's.
  module Paying
    module_function

    # Reader id => who pays for them on the day, for everyone somebody else
    # pays for. With several, the first by the special case's name.
    def payers(on = Date.current)
      ticks = ReaderSpecialCase.joins(:special_case).where(membership_special_cases: { paid_by_another: true })
                               .includes(:payer, special_case: :payer).select { _1.on?(on) }
      ticks.sort_by { _1.special_case.name.downcase }.each_with_object({}) do |tick, payers|
        payers[tick.reader_id] ||= tick.who_pays if tick.who_pays
      end
    end

    # The members a reader pays for on the day.
    def members_of(payer, on = Date.current)
      RadiantReader::Reader.where(id: payers(on).select { |_, by| by.id == payer.id }.keys).to_a
    end

    # Who's asked to renew a member who has none of the year's subscription.
    def payer_of(member, on = Date.current) = member.special_case_ticks_on(on).filter_map(&:who_pays).first

    def orders_of(payer) = Order.where(payer_id: payer.id).joins(:subscription).where(subscriptions: { cancelled_on: nil })

    # Whether anything would be left without its payer.
    def needed?(reader)
      ReaderSpecialCase.where.not(reader_id: reader.id).exists?(payer_id: reader.id) ||
        SpecialCase.exists?(payer_id: reader.id) || orders_of(reader).exists?(paid_on: nil)
    end

    # How a payer is shown in the box they're chosen in, and found again
    # from it. Someone's email address or full name does too, if it's only
    # one reader's.
    def label(reader) = reader && I18n.t("radiant_membership_manager.admin.special_cases.payer.label", name: reader.name, id: reader.id)

    def find(text)
      text = text.to_s.strip
      return if text.empty?

      readers = RadiantReader::Reader.unscoped
      shown = readers.find_by(id: text[/(\d+)\)\z/, 1])
      return shown if shown && label(shown) == text

      found = readers.where(email: text).or(readers.where(name: text)).limit(2).to_a
      found.first if found.one?
    end

    # Readers whose name, email address or organisation has the text in it.
    def search(text, limit: 20)
      text = text.to_s.strip
      return [] if text.length < 2

      like = "%#{RadiantReader::Reader.sanitize_sql_like(text)}%"
      columns = %w[name forename surname email organisation post_organisation]
      table = RadiantReader::Reader.arel_table
      RadiantReader::Reader.where(columns.map { table[_1].matches(like, "\\") }.reduce(:or)).limit(limit).to_a
    end

    # Emails the payer a link to an invoice. Whether it was sent.
    def email_invoice(subscription)
      order = subscription.order
      return false unless order&.payer && !order.paid? && emailable?(order.payer)

      MembershipMailer.invoice(subscription).deliver_now
      true
    rescue StandardError => e
      Rails.logger.error "The invoice email to payer #{order.payer_id} failed: #{e.class}: #{e.message}"
      false
    end

    def emailable?(reader) = reader.email.present? && reader.has_real_email_address?
  end
end
