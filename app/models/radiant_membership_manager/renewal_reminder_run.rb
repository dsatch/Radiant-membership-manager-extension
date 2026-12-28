module RadiantMembershipManager
  # Sending the yearly renewal reminders (RenewalReminders), from the
  # radiant_membership_manager:renewal_reminders task. Someone whose
  # renewal would be free isn't reminded, as before.
  class RenewalReminderRun
    Result = Data.define(:sent, :failed)

    attr_reader :on, :pricing

    def initialize(on: Date.current, pricing: Pricing.new)
      @on = on
      @pricing = pricing
    end

    # [reader, subscription] for each to remind.
    def due
      @due ||= begin
        readers = candidates
        RenewalReminders.to_remind(readers.map { rule(_1) }, on:, placeholder: pricing.organisation.method(:placeholder_email?))
                        .map { |rule, sub| [readers.find { _1.id == rule.id }, sub] }
                        .reject { |reader, sub| free?(reader, sub) }
      end
    end

    # One that can't be sent doesn't stop the rest. Whoever pays for members
    # is sent one email for all of them (Paying).
    def deliver
      sent, failed = [], []
      paid_for, own = due.partition { |reader, _| payers[reader.id] }
      paid_for.map(&:first).group_by { payers[_1.id] }.each do |payer, readers|
        MembershipMailer.payer_renewals(payer, readers, year: on.year + 1, organisation: pricing.organisation).deliver_now
        sent.concat(readers)
        readers.each { yield _1 } if block_given?
      rescue StandardError => e
        Rails.logger.error "The renewal reminder to payer #{payer.id} failed: #{e.class}: #{e.message}"
        failed.concat(readers.map { [_1, e] })
      end
      own.each do |reader, sub|
        MembershipMailer.renewal_reminder(reader, days: RenewalReminders.days_left(sub, on), organisation: pricing.organisation).deliver_now
        sent << reader
        yield reader if block_given?
      rescue StandardError => e
        Rails.logger.error "The renewal reminder to reader #{reader.id} failed: #{e.class}: #{e.message}"
        failed << [reader, e]
      end
      Result.new(sent:, failed:)
    end

    private

    def candidates
      ending = Subscription.expiring_on(Term.year(on.year).expires_on).select(:reader_id)
      RadiantReader::Reader.where(id: ending).includes(subscriptions: :order).to_a
    end

    def payers = @payers ||= Paying.payers(Term.year(on.year + 1).begins_on)

    # It's the payer's email address that matters, for those with one.
    def rule(reader)
      asked = payers[reader.id] || reader
      AdminSubscriptions::BatchReader.new(id: reader.id, postcode: asked.postcode, email: asked.email,
                                          disallow_renewal_mails: asked.disallow_renewal_mails,
                                          subscriptions: reader.subscriptions.map(&:to_rule))
    end

    # A choice no longer offered still needs the member to renew.
    def free?(reader, sub)
      form = AdminSubscriptions.renewal_form(sub, on.year + 1)
      form = form.with(choices: form.choices.merge(contribution: nil))
      !pricing.quote(reader, form).total.positive?
    rescue PriceCalculator::InvalidChoice
      false
    end
  end
end
