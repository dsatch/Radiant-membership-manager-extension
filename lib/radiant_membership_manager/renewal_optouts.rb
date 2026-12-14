require "radiant_membership_manager/members"

module RadiantMembershipManager
  # The renewal opt-outs report: the members report, for the readers who
  # have asked not to get subscription renewal emails. Ported from NZFFA's
  # Admin::ReportsController#members_w_subscription_renewal_optout
  # (bf0b6f3, added September 2018), which was the members report with
  # Reader.find_all_by_disallow_renewal_mails(true) for its readers and
  # without the disallow_renewal_mails column, every row's being true.
  class RenewalOptouts < Members
    def columns = super - ["disallow_renewal_mails"]

    # The readers given who have opted out and have a membership status,
    # in the order given (the old report's was every reader who opted
    # out, by name, as the reader extension orders readers).
    def rows(members, on: Date.today) = super(members.select { |m| m.reader.disallow_renewal_mails == true }, on:)

    # The download's file name, such as
    # nzffa_members_w_subscription_renewal_optout_2026-12-14.csv. (The old
    # one was separated by tabs, though named .csv, had the time too, with
    # colons, and closed its quotes before ".csv".)
    def filename(on:) = Reports.filename(organisation.short_name, "members_w_subscription_renewal_optout", on:)

    private

    def row(member, status) = super[0...-1]
  end
end
