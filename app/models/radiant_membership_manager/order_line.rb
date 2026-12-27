require "json"

module RadiantMembershipManager
  # One line of an order, from the old app/models/order_line.rb: a kind, a
  # particular (what it's for) and an amount, negative for a refund. Lines
  # priced by the rules also keep the Line they came from: its key,
  # quantity, unit price, account codes and tracking, for upgrades and the
  # invoice in the accounts.
  class OrderLine < ActiveRecord::Base
    belongs_to :order
    delegate :subscription_id, :payment_method, :paid_on, :membership_id, to: :order, allow_nil: true

    # The attributes for a priced Line.
    def self.attributes_for(line)
      { kind: line.kind.to_s, key: line.key, particular: line.description, quantity: line.quantity, unit_amount: line.unit_amount,
        amount: line.amount, is_refundable: line.refundable, current_account_code: line.account_codes[:current],
        advance_account_code: line.account_codes[:advance], tracking: (JSON.generate(line.tracking) if line.tracking.any?) }
    end

    # The Line it was priced as. Kinds the rules don't know (the old
    # "levy" and "extra") count as extras.
    def to_rule
      codes = { current: current_account_code, advance: advance_account_code }.compact
      Line.new(kind: LINE_KINDS.include?(kind.to_s.to_sym) ? kind : :extra, key: key.to_s, description: particular.to_s,
               quantity: self[:quantity] || 1, unit_amount: unit_amount || amount || 0, account_codes: codes,
               refundable: is_refundable, tracking: tracking.present? ? JSON.parse(tracking) : [])
    end

    # How many: the stored quantity, or for an old product line, read
    # from its particular, such as "2x Book (3)", as before.
    def quantity
      return self[:quantity] if self[:quantity]

      match = particular.to_s.match(/(\d+)x.*\((\d)\)/)
      match && match[1].to_i
    end

    def subscription_begins_on = order&.subscription&.begins_on
    def subscription_expires_on = order&.subscription&.expires_on
  end
end
