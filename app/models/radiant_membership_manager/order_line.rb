module RadiantMembershipManager
  # One line of an order, from the old app/models/order_line.rb: a kind, a
  # particular (what it's for) and an amount, negative for a refund.
  class OrderLine < ActiveRecord::Base
    belongs_to :order
    delegate :subscription_id, :payment_method, :paid_on, :membership_id, to: :order, allow_nil: true

    # How many of a product, from a product line's particular, such as
    # "2x Book (3)", as before.
    def quantity
      match = particular.to_s.match(/(\d+)x.*\((\d)\)/)
      match && match[1].to_i
    end

    def subscription_begins_on = order&.subscription&.begins_on
    def subscription_expires_on = order&.subscription&.expires_on
  end
end
