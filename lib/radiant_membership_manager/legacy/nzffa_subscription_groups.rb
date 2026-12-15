module RadiantMembershipManager
  module Legacy
    # NZFFA's branches, action groups and Farm Forestry Timbers marketplace
    # group as SubscriptionGroup records. Each was a reader group with a
    # "Xero account codes" field: the levy's current account, then its
    # advance account, then the admin levy's current account. The admin
    # levy paid in advance went to the second, the levy's advance account,
    # as Order#add_order_lines_to_invoice sent it. Branches and action
    # groups had an annual levy each; the marketplace group's was the
    # nzffa.full_member_marketplace_levy setting, passed in as its levy.
    module NzffaSubscriptionGroups
      # groups: [{ id:, annual_levy:, account_codes: }]
      def self.records(groups)
        groups.map do |group|
          codes = group[:account_codes].to_s.split(",")
          SubscriptionGroup.new(group_id: group[:id], annual_levy: group[:annual_levy].to_i,
                                current_account_code: codes[0], advance_account_code: codes[1],
                                admin_current_account_code: codes[2], admin_advance_account_code: codes[1])
        end
      end
    end
  end
end
