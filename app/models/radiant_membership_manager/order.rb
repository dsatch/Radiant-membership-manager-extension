module RadiantMembershipManager
  # What a member is charged for a subscription, line by line, from the old
  # app/models/order.rb. The payment rules are OrderPayment's; the Xero
  # invoice is Xero::InvoiceBuilder's.
  #
  # Kept as before: the amount is the lines' total, never below 0; an
  # unpaid order that costs nothing is paid today with no charge; a paid
  # order needs a known payment method; an order paid online can't be
  # deleted; marking an order paid cancels the subscription it replaces;
  # orders list newest first.
  #
  # Still to come, with the pages and the Xero sync that use them: paid!
  # (which sends the donation receipt and products notice), and creating
  # and updating the Xero invoice. The
  # NZFFA-only levy helpers (admin_and_forest_size_levy and the like) aren't
  # ported: lines carry their own keys now.
  class Order < ActiveRecord::Base
    belongs_to :subscription, dependent: :destroy
    belongs_to :old_subscription, class_name: "RadiantMembershipManager::Subscription", optional: true
    has_many :order_lines, dependent: :destroy
    has_many :refundable_order_lines, -> { where(is_refundable: true) }, class_name: "RadiantMembershipManager::OrderLine"
    has_many :charge_order_lines, -> { where(amount: 0..) }, class_name: "RadiantMembershipManager::OrderLine"
    has_many :refund_order_lines, -> { where(amount: ...0) }, class_name: "RadiantMembershipManager::OrderLine"
    accepts_nested_attributes_for :order_lines, reject_if: :all_blank

    delegate :reader, to: :subscription, allow_nil: true

    default_scope { order(created_at: :desc) }

    scope :synced_to_xero, -> { where.not(xero_id: nil).where(needs_xero_update: false) }
    scope :not_synced_to_xero, -> { where(xero_id: nil).or(where(needs_xero_update: true)) }
    scope :with_not_zero_amount, -> { where.not(amount: 0) }

    before_validation :settle
    validates :amount, presence: true, numericality: true
    validate { OrderPayment.errors(paid_on:, payment_method:).each { |attribute, message| errors.add(attribute, message) } }
    after_save :cancel_replaced_subscription, if: -> { OrderPayment.just_paid?(paid_on_was: paid_on_before_last_save, paid_on:) && saved_change_to_paid_on? }
    before_destroy :check_deletable

    def paid? = paid_on.present?
    def deletable? = OrderPayment.deletable?(paid_on:, payment_method:)
    def membership_id = reader&.membership_id

    def calculate_amount
      total = order_lines.reject(&:marked_for_destruction?).sum { |line| line.amount.to_d }
      total.negative? ? 0 : total
    end

    # Product lines: "product" from the rules, "extra_product" on old orders.
    def extra_product_order_lines = order_lines.select { |line| %w[product extra_product].include?(line.kind) }

    # Replaces the lines with a priced draft's (OrderDraft) and sets the
    # amount from them.
    def lines_from(lines)
      self.order_lines = lines.map { |line| OrderLine.new(OrderLine.attributes_for(line)) }
      self.amount = calculate_amount
    end
    def has_extra_products? = extra_product_order_lines.any?

    private

    def settle
      self.amount = calculate_amount
      self.paid_on, self.payment_method = OrderPayment.settle(amount:, paid_on:, payment_method:, today: Date.current)
    end

    def cancel_replaced_subscription = old_subscription&.cancel!

    def check_deletable
      return if deletable?

      errors.add(:base, "You cannot delete an order that has been paid online")
      throw :abort
    end
  end
end
