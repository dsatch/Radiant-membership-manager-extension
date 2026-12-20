module RadiantMembershipManager
  # One run of the weekly payment sync, from the old XeroSync: when it
  # finished, and the orders it marked paid. Running it is Xero::Sync's,
  # wired up with the sync task.
  class XeroSync < ActiveRecord::Base
    has_many :xero_order_syncs
    default_scope { order(created_at: :desc) }
    scope :completed, -> { where.not(completed_at: nil) }
  end
end
