module RadiantMembershipManager
  # Who is sent the yearly renewal reminder: from NZFFA's
  # subscription_email_warnings task. Each reader with a running
  # subscription ending this year who hasn't paid for next year and hasn't
  # opted out of renewal emails.
  #
  # Changes: members with a placeholder address are left out, since theirs
  # are the forms to post (AdminSubscriptions.to_post); and a reader with
  # two subscriptions ending is reminded once, of the newest.
  module RenewalReminders
    module_function

    # readers: AdminSubscriptions::BatchReader. Gives [reader, subscription]
    # for each to remind, by reader.
    def to_remind(readers, on:, placeholder:)
      year_end = Term.year(on.year).expires_on
      readers.filter_map do |reader|
        next if reader.email.to_s.strip.empty? || placeholder.call(reader.email) || reader.disallow_renewal_mails
        next if AdminSubscriptions.next_year?(reader.subscriptions, on)

        ending = reader.subscriptions.select { _1.expires_on == year_end && _1.active_on?(on) }.max_by(&:id)
        [reader, ending] if ending
      end.sort_by { |reader, _| reader.id }
    end

    def days_left(subscription, on) = (subscription.expires_on - on).to_i
  end
end
