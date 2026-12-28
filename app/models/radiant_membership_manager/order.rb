module RadiantMembershipManager
  # What a member is charged for a subscription, line by line, from the old
  # app/models/order.rb. The payment rules are OrderPayment's; sending
  # orders to the accounts is the accounting extension's (Accounting).
  #
  # Kept as before: the amount is the lines' total, never below 0; an
  # unpaid order that costs nothing is paid today with no charge; a paid
  # order needs a known payment method; an order paid online can't be
  # deleted; marking an order paid cancels the subscription it replaces;
  # orders list newest first.
  #
  # Changed, as Dean decided on 24 December 2026: however an order comes to
  # be paid, the member is put in the groups they subscribed to. Before,
  # that was only for payments online or entered on the order's admin page,
  # not those from the accounts or an order that costs nothing.
  #
  # paid! marks it paid and sends the member's receipt (Dean, 26 December
  # 2026), the donation receipt and the products notice.
  # A new order is given to the accounting extension as it's made, if
  # there's one, as orders were sent to Xero before. The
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

    # Who pays it, if it isn't the member (Paying). Kept from when it was
    # made: choosing somebody else later is for the next one.
    belongs_to :payer, class_name: "RadiantReader::Reader", optional: true

    delegate :reader, to: :subscription, allow_nil: true

    default_scope { order(created_at: :desc) }

    # The id its invoice has in the accounts, and whether it has changed
    # since it was sent (Accounting); the columns have their old names.
    alias_attribute :accounts_id, :xero_id
    alias_attribute :needs_accounts_update, :needs_xero_update

    scope :in_accounts, -> { where.not(accounts_id: nil).where(needs_accounts_update: false) }
    scope :not_in_accounts, -> { where(accounts_id: nil).or(where(needs_accounts_update: true)) }
    scope :with_not_zero_amount, -> { where.not(amount: 0) }

    before_validation :settle
    before_create :find_payer
    validates :amount, presence: true, numericality: true
    validate { OrderPayment.errors(paid_on:, payment_method:).each { |attribute, message| errors.add(attribute, message) } }
    after_save :cancel_replaced_subscription, if: :just_paid?
    after_save :give_groups, if: :just_paid?
    before_destroy :check_deletable
    after_create_commit :send_to_accounts

    def paid? = paid_on.present?
    def deletable? = OrderPayment.deletable?(paid_on:, payment_method:)

    # Who the invoice is for: the payer, or the member. A form printed
    # before there's an invoice has who'd pay it.
    def bill_to = payer || (payer_now if new_record?) || reader
    def paid_by_another? = !reader.nil? && bill_to != reader

    # Who pays, as things are now. One the accounts have keeps its payer,
    # since their invoice does.
    def find_payer
      self.payer = payer_now if accounts_id.blank?
    end

    def membership_id = reader&.member_number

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

    # Marks the order paid by a method on a day, as Order#paid! did: the
    # subscription it replaces is cancelled (after_save), and the member's
    # donation receipt and the office's products notice are sent when
    # due. Saved without its checks, as the old update_attribute was.
    def paid!(method, on: Date.current, pricing: Pricing.new)
      paid = OrderPayment.pay(method, on:, replaces_subscription: old_subscription.present?,
                                      donation_receipt: !donation_receipt(pricing, on).nil?,
                                      products: ProductsNotice.due?(order_lines.map(&:to_rule)))
      self.payment_method = paid.payment_method
      self.paid_on = paid.paid_on
      save!(validate: false)
      email_receipt
      MembershipMailer.donation_receipt(donation_receipt(pricing, on)).deliver_now if paid.donation_receipt
      MembershipMailer.notice(products_notice(pricing.organisation)).deliver_now if paid.products_notice
      paid
    end

    # Emails who paid a link to the receipt, unless it cost nothing or
    # they've no email address. The payment stands if it can't be sent.
    def email_receipt
      return false unless paid? && amount.to_d.positive? && bill_to && Paying.emailable?(bill_to)

      MembershipMailer.receipt(self).deliver_now
      true
    rescue StandardError => e
      Rails.logger.error "The receipt for order #{id} wasn't emailed: #{e.class}: #{e.message}"
      false
    end

    # The receipt due for the subscription's donation, or nil. It's for who
    # gave the money.
    def donation_receipt(pricing, paid_on = self.paid_on)
      donations = pricing.donations
      sub = subscription
      return unless donations && sub && reader

      donations.receipt_for(organisation: pricing.organisation, amount: sub.contribution_amount, donation: sub.contribution_is_donation,
                            name: bill_to.name, address_lines: bill_to.postal_address.to_s.lines.map(&:strip),
                            email: bill_to.email, paid_on:)
    end

    def products_notice(organisation)
      ProductsNotice.new(organisation:, order_id: id, name: reader.name, membership_id: reader.member_number,
                         address: reader.postal_address.to_s, products: order_lines.map(&:to_rule))
    end

    private

    def payer_now = reader&.payer_on(subscription.begins_on)

    def settle
      self.amount = calculate_amount
      self.paid_on, self.payment_method = OrderPayment.settle(amount:, paid_on:, payment_method:, today: Date.current)
    end

    def just_paid? = saved_change_to_paid_on? && OrderPayment.just_paid?(paid_on_was: paid_on_before_last_save, paid_on:)
    def cancel_replaced_subscription = old_subscription&.cancel!

    # Read afresh, since the subscription here may not know it's paid yet.
    def give_groups = Subscription.find_by(id: subscription_id)&.apply_groups!

    # As the old after_create :create_xero_invoice, never stopping the
    # order being made.
    def send_to_accounts
      Accounting.current.order_made(self)
    rescue StandardError => e
      Rails.logger.warn("Order #{id} wasn't sent to the accounts: #{e.message}")
    end

    def check_deletable
      return if deletable?

      errors.add(:base, "You cannot delete an order that has been paid online")
      throw :abort
    end
  end
end
