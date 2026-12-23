module RadiantMembershipManager
  # Sends the emails the rules write: the office's notices (PaymentNotice,
  # ProductsNotice), as plain text, the member's donation receipt
  # (DonationReceipt), laid out as NZFFA's BackOfficeMailer's was, and the
  # yearly renewal reminder. Sent at
  # once, as before.
  class MembershipMailer < ActionMailer::Base
    # A notice with to, from, subject and a plain-text body. Not sent when
    # it has nobody to go to (no back-office addresses in Settings).
    def notice(notice)
      return if notice.to.empty?

      mail(to: notice.to, from: notice.from, subject: notice.subject) do |format|
        format.text { render plain: notice.body }
      end
    end

    # The yearly renewal reminder, from NZFFA's
    # NotifySubscriber#subscription_expiring_soon.
    def renewal_reminder(reader, days:, organisation: RadiantMembershipManager.organisation)
      @reader, @days, @short_name = reader, days, organisation.short_name
      @renew_url = MemberLinks.url(:renew_subscriptions_url, reader)
      @print_url = MemberLinks.url(:print_renewal_subscriptions_url, reader)
      mail(to: reader.email, from: organisation.sender, reply_to: organisation.reply_to_email,
           subject: t("radiant_membership_manager.renewal_reminder.subject", short_name: @short_name, count: days))
    end

    # To someone a branch admin has registered as a friend of their group:
    # who registered them, and a link to choose a password.
    def friend_registered(reader, group:, by:, organisation: RadiantMembershipManager.organisation)
      @reader, @group, @by, @short_name = reader, group, by, organisation.short_name
      @password_url = MemberLinks.password_url(reader)
      @reset_url = MemberLinks.password_reset_url
      mail(to: reader.email, from: organisation.sender, reply_to: organisation.reply_to_email,
           subject: t("radiant_membership_manager.friends.email.subject", group: group.name))
    end

    def donation_receipt(receipt)
      @receipt = receipt
      mail(to: receipt.to, cc: receipt.cc, from: receipt.from, subject: receipt.subject)
    end
  end
end
