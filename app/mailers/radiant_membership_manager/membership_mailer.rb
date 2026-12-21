module RadiantMembershipManager
  # Sends the emails the rules write: the office's notices (PaymentNotice,
  # ProductsNotice), as plain text, and the member's donation receipt
  # (DonationReceipt), laid out as NZFFA's BackOfficeMailer's was. Sent at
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

    def donation_receipt(receipt)
      @receipt = receipt
      mail(to: receipt.to, cc: receipt.cc, from: receipt.from, subject: receipt.subject)
    end
  end
end
