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

    # To someone a group admin has registered as a friend of their group:
    # who registered them, and a link to choose a password.
    def friend_registered(reader, group:, by:, organisation: RadiantMembershipManager.organisation)
      @reader, @group, @by, @short_name = reader, group, by, organisation.short_name
      @password_url = MemberLinks.password_url(reader)
      @reset_url = MemberLinks.password_reset_url
      mail(to: reader.email, from: organisation.sender, reply_to: organisation.reply_to_email,
           subject: t("radiant_membership_manager.friends.email.subject", group: group.name))
    end

    # To someone whose application is approved (Dean, 26 December 2026): a
    # member now, sent their invoice, or, without a subscription, asked to
    # choose one and pay.
    def application_approved(application, subscription)
      kind, url = if subscription.nil? then ["choose", MemberLinks.url(:join_url, application.reader)]
                  elsif subscription.paid? then ["member", account_url]
                  elsif (payer = subscription.order.payer) then ["paid_by", account_url]
                  else ["invoice", invoice_url(subscription)]
                  end
      letter(application.reader, "approved", %W[approved.intro approved.#{kind}_html], url:, payer: payer&.name)
    end

    def application_declined(application)
      letter(application.reader, "declined", ["declined.intro"], also: application.decline_reason.presence)
    end

    # A link to an unpaid invoice, for the member or whoever pays for them
    # (Paying).
    def invoice(subscription, renewal: false)
      if (payer = subscription.order.payer)
        return letter(payer, "payer_invoice", %w[payer_invoice.intro payer_invoice.link_html payer_invoice.all_html], url: invoice_url(subscription),
                      also_url: paying_url(payer), member: subscription.reader.name, year: subscription.expires_on.year)
      end

      letter(subscription.reader, "invoice", [renewal ? "invoice.renewal" : "invoice.joining", "invoice.link_html"],
             url: invoice_url(subscription), year: subscription.expires_on.year)
    end

    # Asks a member to renew, where that isn't done by paying on the website.
    def renewal_request(reader, year:)
      letter(reader, "renewal", %w[renewal.intro renewal.link_html], url: MemberLinks.url(:renew_membership_url, reader), year:)
    end

    # The same to whoever pays for them, once for everyone they pay for.
    def payer_renewals(payer, members, year:, organisation: RadiantMembershipManager.organisation)
      letter(payer, "payer_renewals", %w[payer_renewals.intro payer_renewals.link_html], url: paying_url(payer), year:,
             members: members.map(&:name).sort_by(&:downcase).to_sentence, organisation:)
    end

    # A link to the receipt for an order that's been paid.
    def receipt(order)
      if order.payer
        return letter(order.payer, "payer_receipt", %w[payer_receipt.intro receipt.link_html], url: invoice_url(order.subscription),
                      amount: AdminOrders.money(order.amount), member: order.reader.name)
      end

      letter(order.reader, "receipt", %w[receipt.intro receipt.link_html], url: invoice_url(order.subscription),
             amount: AdminOrders.money(order.amount))
    end

    def donation_receipt(receipt)
      @receipt = receipt
      mail(to: receipt.to, cc: receipt.cc, from: receipt.from, subject: receipt.subject)
    end

    private

    def invoice_url(subscription)
      payer = subscription.order&.payer
      return MemberLinks.url(:paying_invoice_url, payer, id: subscription.order.id) if payer

      MemberLinks.url(:print_subscriptions_url, subscription.reader, id: subscription.id)
    end

    def paying_url(payer) = MemberLinks.url(:paying_url, payer)
    def account_url = MemberLinks.at_website(RadiantReader::Engine, :reader_dashboard_url)

    # An email to a reader, its subject and paragraphs from the locale's
    # letters. also: a paragraph of its own, as typed.
    def letter(reader, name, paragraphs, url: nil, also: nil, also_url: nil, organisation: RadiantMembershipManager.organisation, **values)
      @reader, @short_name = reader, organisation.short_name
      @values = values = { **organisation.interpolations, **values }
      @paragraphs, @url, @also, @also_url = paragraphs, url, also, also_url
      mail(to: reader.email, from: organisation.sender, reply_to: organisation.reply_to_email,
           subject: I18n.t("radiant_membership_manager.letters.#{name}.subject", **values), template_name: "letter")
    end
  end
end
