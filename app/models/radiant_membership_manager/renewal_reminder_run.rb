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

    # One that can't be sent doesn't stop the rest.
    def deliver
      sent, failed = [], []
      due.each do |reader, sub|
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

    def rule(reader)
      AdminSubscriptions::BatchReader.new(id: reader.id, postcode: reader.postcode, email: reader.email,
                                          disallow_renewal_mails: reader.disallow_renewal_mails,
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
