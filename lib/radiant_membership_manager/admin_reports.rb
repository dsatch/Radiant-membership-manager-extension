module RadiantMembershipManager
  # What the admin reports page shows, for the engine to draw: the reports
  # it offers, and the count of active subscriptions by main group. Ported
  # from Admin::ReportsController#index and its view (bf0b6f3 on NZFFA's
  # site, and Specialty Timbers' production branch, which added the count).
  module AdminReports
    # The reports, by their old addresses (/admin/reports/<key>), in the
    # old page's order. The newsletter selection report, which the old
    # page didn't link, comes last.
    KEYS = %i[payments allocations members members_w_subscription_renewal_optout deliveries expiries
              past_members_no_subscription members_without_address national_newsletter_members_selection].freeze

    module_function

    # The reports the organisation's settings allow: the magazine deliveries
    # only with a magazine that's posted, members without an address only
    # where one's needed, the past members report only with a
    # members group, and the newsletter selection only with its groups set.
    def offered(organisation)
      KEYS.select do |key|
        case key
        when :deliveries then organisation.posted_magazine?
        when :members_without_address then MissingAddresses.offered?(organisation)
        when :past_members_no_subscription then !organisation.members_group_id.nil?
        when :national_newsletter_members_selection then !organisation.newsletter_selection_settings.nil?
        else true
        end
      end
    end

    def offered?(organisation, key) = offered(organisation).include?(key.to_sym)

    # Specialty Timbers' "Active subscription councillor votes": for each
    # main group, the number of active subscriptions that chose it, as
    # [name, count], groups in the order their first subscription comes.
    # Subscriptions without a main group are left out, as before. Shown,
    # as Dean decided on 21 December 2026, whenever the organisation has
    # main groups, as "Active subscriptions by main group". Fix (missing
    # group): a main group that no longer exists is left out (the old page
    # failed).
    # subscriptions: [main group id] of each active subscription.
    # groups: the reader groups (Groups).
    def main_group_counts(main_group_ids, groups)
      main_group_ids.compact.tally.filter_map { |id, count| (group = groups.find(id)) && [group.name, count] }
    end
  end
end
