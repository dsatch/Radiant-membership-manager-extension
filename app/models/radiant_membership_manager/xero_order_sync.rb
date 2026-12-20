module RadiantMembershipManager
  # A payment the sync found for an order's invoice.
  class XeroOrderSync < ActiveRecord::Base
    belongs_to :xero_sync, counter_cache: true
    belongs_to :order
  end
end
