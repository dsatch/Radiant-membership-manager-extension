module RadiantMembershipManager
  module Legacy
    # NZFFA's branches and action groups as Branch records. They were reader
    # groups below the branches and action groups holders, each with an
    # annual levy and a "Xero account codes" field: the levy's current
    # account, then its advance account, then the admin levy's current
    # account. The admin levy paid in advance went to the second, the
    # levy's advance account, as Order#add_order_lines_to_invoice sent it.
    module NzffaBranches
      # groups: [{ id:, name:, annual_levy:, account_codes:, kind: :branch or :action_group }]
      def self.records(groups)
        groups.each_with_index.map do |group, position|
          codes = group[:account_codes].to_s.split(",")
          Branch.new(key: key_for(group[:name]), name: group[:name], kind: group[:kind], annual_levy: group[:annual_levy].to_i,
                     current_account_code: codes[0], advance_account_code: codes[1],
                     admin_current_account_code: codes[2], admin_advance_account_code: codes[1],
                     group_id: group[:id], position:)
        end
      end

      def self.key_for(name) = name.to_s.downcase.gsub(/[^a-z0-9]+/, "_").gsub(/\A_+|_+\z/, "")
    end
  end
end
