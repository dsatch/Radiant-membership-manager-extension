module RadiantMembershipManager
  # Renewing everyone's membership for a year, where the organisation takes
  # no payments on its website (Dean, 26 December 2026): an email asking
  # each member to renew, or renewing them all at once.
  #
  # Those due are the readers whose paid subscription runs to the end of
  # the year before, who haven't resigned or been renewed already, paid
  # for or not.
  class Renewals
    # not_emailed: renewed, but their invoice couldn't be emailed.
    Result = Data.define(:done, :failed, :not_emailed)

    attr_reader :year, :pricing

    # The years there may be renewals for: this one and the next.
    def self.years(on = Date.current) = [on.year, on.year + 1]
    # The one to offer first: next year in the second half of the year.
    def self.next_year(on = Date.current) = on.month > 6 ? on.year + 1 : on.year

    def initialize(year, pricing: Pricing.new)
      @year = year
      @pricing = pricing
    end

    # The subscriptions to renew, one a reader, by their name.
    def due
      @due ||= begin
        ending = Subscription.paid.where(expires_on: Term.year(year - 1).expires_on).includes(:order, reader: :groups).newest_first
        renewed = Subscription.where(cancelled_on: nil, expires_on: Term.year(year).expires_on..).pluck(:reader_id)
        ending.select(&:reader).uniq(&:reader_id).reject { |sub| renewed.include?(sub.reader_id) || sub.reader.resigned? }
              .sort_by { _1.reader.name.to_s.downcase }
      end
    end

    # Those the renewal email can go to, and the rest: no real address, or
    # they've asked for no renewal emails.
    def by_email = due.select { |sub| emailable?(asked(sub)) && !asked(sub).disallow_renewal_mails }
    def by_post = due - by_email

    # Who's asked to renew it: the member, or whoever pays for them (Paying).
    def asked(sub) = payers[sub.reader_id] || sub.reader

    # Emails each a link to renew, and each payer one email for everyone they
    # pay for.
    def email
      paid_for, own = by_email.partition { payers[_1.reader_id] }
      result = each(own) { |sub| MembershipMailer.renewal_request(sub.reader, year:).deliver_now }
      paid_for.group_by { asked(_1) }.each do |payer, subs|
        MembershipMailer.payer_renewals(payer, subs.map(&:reader), year:).deliver_now
        result.done.concat(subs.map(&:reader))
      rescue StandardError => e
        Rails.logger.error "The renewal email to payer #{payer.id} failed: #{e.class}: #{e.message}"
        result.failed.concat(subs.map { [_1.reader, e] })
      end
      result
    end

    # Renews everyone. Where it isn't free, each is emailed a link to their
    # invoice, or it's among invoices_to_print.
    def renew
      not_emailed = []
      result = each(due) do |sub|
        renewed = Enrolment.new(sub.reader, pricing:).renew(sub, year:)
        next if renewed.paid? || !emailable?(renewed.order.bill_to)

        begin
          MembershipMailer.invoice(renewed, renewal: true).deliver_now
        rescue StandardError => e
          Rails.logger.error "The invoice email for reader #{sub.reader_id} failed: #{e.class}: #{e.message}"
          not_emailed << sub.reader
        end
      end
      @due = nil
      result.with(not_emailed:)
    end

    # The year's unpaid invoices with nobody to email them to.
    def invoices_to_print
      Subscription.where(cancelled_on: nil, expires_on: Term.year(year).expires_on).includes(:order, :reader)
                  .select { |sub| sub.order && !sub.paid? && sub.reader && !emailable?(sub.order.bill_to) }.sort_by { _1.reader.name.to_s.downcase }
    end

    private

    def payers = @payers ||= Paying.payers(Term.year(year).begins_on)
    def emailable?(reader) = Paying.emailable?(reader)

    # One that fails doesn't stop the rest.
    def each(subscriptions)
      done, failed = [], []
      subscriptions.each do |sub|
        yield sub
        done << sub.reader
      rescue StandardError => e
        Rails.logger.error "Renewing reader #{sub.reader_id} for #{year} failed: #{e.class}: #{e.message}"
        failed << [sub.reader, e]
      end
      Result.new(done:, failed:, not_emailed: [])
    end
  end
end
