module RadiantMembershipManager
  # One run of the weekly payment sync, from the old XeroSync: when it
  # finished, and the payments it matched to orders. XeroInvoicing runs
  # it, from the Xero page or the weekly task.
  class XeroSync < ActiveRecord::Base
    has_many :xero_order_syncs
    default_scope { order(created_at: :desc) }
    scope :completed, -> { where.not(completed_at: nil) }
  end
end
