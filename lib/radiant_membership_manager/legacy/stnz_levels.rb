module RadiantMembershipManager
  module Legacy
    # Specialty Timbers' levies as level records, ready for when it starts
    # charging members. It hasn't yet: its Rails 2.3 site was adapted from
    # NZFFA's in 2025 but no member has been levied, so this carries over
    # the set-up it prepared rather than charges anyone has paid.
    #
    # The prices come from its settings, as CreateOrder would read them
    # (whole dollars: "50" is 50, blank is 0). The Xero account codes come
    # from where Order#add_order_lines_to_invoice would find them:
    #
    # - business sizes: written into the code, 4-1400, 4-1402 and 4-1403,
    #   and 2-3350 for all three when paid in advance
    # - the marketplace levy: the marketplace group's "Xero account codes"
    #   field, the first for the current year and the second for advance.
    #   The marketplace group is a subscription group, below the members
    #   group, so its levy is its SubscriptionGroup record
    #   (marketplace_group), not an add-on
    # - the admin levy: none that would work. NZFFA's code invoiced it to
    #   the member's main branch; the 2025 adaptation labelled it "Admin
    #   Levy" instead, so the code would look for a group of that name and
    #   then call Group.tgm_groups (NZFFA's magazine groups, now
    #   Magazine#magazine_group_ids), which the production branch no
    #   longer has. The levy would be left off the invoice, or invoicing
    #   would fail. Its codes must be given; without them the levels
    #   aren't valid.
    #
    # Keys are the values the old code used for business_size ("small",
    # "medium", "large"). The subscriptions inherited from NZFFA have no
    # business size (the column was added empty in September 2025), so
    # their members choose a level when they first subscribe. Names are
    # the old invoice descriptions. Three business sizes need membership
    # levels switched on (membership.features.levels?).
    module StnzLevels
      SIZES = { "small" => "4-1400", "medium" => "4-1402", "large" => "4-1403" }.freeze
      SIZE_ADVANCE_ACCOUNT = "2-3350"

      # settings: the old Radiant settings, { "stnz.admin_levy" => "34", ... }.
      # admin_levy_account_codes: { current:, advance: }, decided afresh.
      def self.records(settings:, admin_levy_account_codes: {})
        price = ->(key) { settings[key].to_i }
        sizes = SIZES.each_with_index.map do |(size, account), position|
          Level.new(key: size, name: "Business size levy #{size}", annual_price: price.("stnz.business_size_#{size}_levy"),
                    current_account_code: account, advance_account_code: SIZE_ADVANCE_ACCOUNT, position:)
        end
        sizes + [
          Level.new(key: "admin", name: "Admin levy", annual_price: price.("stnz.admin_levy"), kind: :add_on,
                    required: true, waived_for_life_members: true, position: 10,
                    current_account_code: admin_levy_account_codes[:current], advance_account_code: admin_levy_account_codes[:advance])
        ]
      end

      # The marketplace group (stnz.fft_marketplace_group_id) as a
      # subscription group: the marketplace levy, for belongs_to_fft, and
      # the group's account codes text.
      def self.marketplace_group(settings:, account_codes:)
        codes = account_codes.to_s.split(",")
        SubscriptionGroup.new(group_id: Integer(settings["stnz.fft_marketplace_group_id"], 10),
                              annual_levy: settings["stnz.full_member_marketplace_levy"].to_i,
                              current_account_code: codes[0], advance_account_code: codes[1])
      end
    end
  end
end
