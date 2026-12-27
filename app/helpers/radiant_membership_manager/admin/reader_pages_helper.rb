module RadiantMembershipManager
  module Admin
    # For the membership parts of the reader extension's admin pages (the
    # reader and group pages): the prices, for level names, and the member
    # number's heading, which names the organisation from its settings
    # (the old pages said "NZFFA").
    module ReaderPagesHelper
      def pricing = @membership_pricing ||= Pricing.new

      def own_member_numbers? = pricing.organisation.own_member_numbers?

      def membership_id_heading(key)
        t("radiant_membership_manager.admin.readers.#{key}", organisation: pricing.organisation.short_name)
      end
    end
  end
end
