module RadiantMembershipManager
  # A member's subscription for a term, from the old app/models/subscription.rb
  # (Specialty Timbers' production branch; NZFFA's at bf0b6f3 is the same
  # apart from its own columns). What a member chose is in the generic
  # columns (level, add_ons, main_group_id, magazine_*, contribution_*)
  # and its groups; pricing it is PriceCalculator's.
  #
  # A subscription counts as paid when its order has a paid date after
  # 1 January 2001, as before (old orders were marked unpaid with an early
  # date). One change, decided on 17 December 2026: the subscription for
  # next year compares its end date with 31 December as a date. The old
  # query compared it with 23:59:59 that day, which MySQL counts as later,
  # so it never found one.
  #
  # Not ported: belongs_to_fft (NZFFA's marketplace group is now one of the
  # subscription's groups), description (it listed the old membership
  # type) and the refund helpers, which Upgrade replaces.
  class Subscription < ActiveRecord::Base
    PAID_AFTER = Date.new(2001, 1, 1)

    belongs_to :reader, class_name: "RadiantReader::Reader"
    has_one :order, dependent: :destroy
    has_many :group_subscriptions, dependent: :destroy
    has_many :groups, through: :group_subscriptions, class_name: "RadiantReader::Group"

    validates :begins_on, :expires_on, :reader, presence: true

    after_initialize :default_term, if: :new_record?
    after_create { reader.number_member! }

    scope :paid, -> { joins(:order).where(cancelled_on: nil).where(orders: { paid_on: (PAID_AFTER + 1).. }) }
    scope :active, ->(on = Date.current) { paid.where(begins_on: ..on, expires_on: on..) }
    scope :active_for_reader, ->(reader, on = Date.current) { active(on).where(reader_id: reader.id) }
    # Paid and not cancelled, whenever it ran.
    scope :active_anytime, -> { paid }
    scope :expiring_before, ->(date, on = Date.current) { active(on).where(expires_on: ...date) }
    scope :expiring_on, ->(date) { where(expires_on: date, cancelled_on: nil) }
    scope :newest_first, -> { order(id: :desc) }

    def self.last_subscription_for(reader) = where(reader_id: reader.id).newest_first.first
    def self.last_paid_subscription_for(reader) = paid.where(reader_id: reader.id).newest_first.first

    # Running today (begun, not yet at its last day), paid or not.
    def self.current_subscription_for(reader, on = Date.current)
      where(reader_id: reader.id, cancelled_on: nil).where(begins_on: ..on).where("expires_on > ?", on).newest_first.first
    end

    def self.last_year_subscription_for(reader, on = Date.current)
      year = on.year - 1
      paid.where(reader_id: reader.id, begins_on: Date.new(year, 1, 1).., expires_on: ..Date.new(year, 12, 31)).newest_first.first
    end

    def self.next_year_subscription_for(reader, on = Date.current)
      year = on.year + 1
      paid.where(reader_id: reader.id, begins_on: Date.new(year, 1, 1).., expires_on: Date.new(year, 12, 31)..).newest_first.first
    end

    # Whether anyone has ever paid for a subscription.
    def self.any_paid? = joins(:order).where.not(orders: { paid_on: nil }).exists?

    def self.most_recent_subscription_for(reader) = where(reader_id: reader.id, cancelled_on: nil).newest_first.first
    def self.active_subscription_for(reader, on = Date.current) = active(on).where(reader_id: reader.id).newest_first.first

    def paid? = order.present? && order.paid?
    def cancelled? = cancelled_on.present?
    def can_upgrade?(on = Date.current) = paid? && !cancelled? && active?(on)

    def active?(on = Date.current)
      return false if cancelled? || !paid?

      (begins_on..expires_on).cover?(on)
    end

    def cancel!(on = Date.current) = update_attribute(:cancelled_on, on)

    def price_when_sold = (order.amount if order&.paid?)

    # The optional add-ons' keys, as PriceCalculator#quote takes them.
    def add_on_keys = add_ons.to_s.split
    def add_on_keys=(keys)
      self.add_ons = Array(keys).map(&:to_s).reject(&:empty?).join(" ").presence
    end

    # The magazine choice, as PriceCalculator#quote takes it, or nil.
    def magazine_choice = (Magazine::Choice.new(tier: magazine_tier, copies: magazine_copies) if magazine_tier.present?)

    # The form's ticks: the magazine, and a contribution.
    def receive_magazine = magazine_tier.present?
    def contribute = contribution_amount.present?

    # The groups chosen: the main group (if any) and the others.
    def chosen_group_ids = group_subscriptions.map(&:group_id)

    # What the member chose, as MemberSubscriptions and
    # PriceCalculator#quote take it, plus whether a contribution is a
    # donation.
    def choices
      { level: level.presence, add_ons: add_on_keys, magazine: magazine_choice, magazine_only: magazine_only?,
        main_group: main_group_id, groups: chosen_group_ids - [main_group_id], contribution: contribution_amount,
        contribution_is_donation: contribution_is_donation? }
    end

    def choices=(chosen)
      self.level = chosen[:level].presence
      self.add_on_keys = chosen[:add_ons]
      magazine = chosen[:magazine]
      self.magazine_tier = magazine&.tier
      self.magazine_copies = magazine&.copies || 1
      self.magazine_only = chosen[:magazine_only] ? true : false
      self.main_group_id = chosen[:main_group]
      self.contribution_amount = chosen[:contribution]
      self.contribution_is_donation = chosen[:contribution_is_donation] ? true : false
      ids = ([chosen[:main_group]] + Array(chosen[:groups])).compact.map(&:to_i).uniq
      self.group_subscriptions = ids.map { GroupSubscription.new(group_id: _1) }
    end

    # The subscription as MemberSubscriptions takes it.
    # Puts the reader in the groups this subscription gives, once it's
    # active, as AppliesSubscriptionGroups did when an order was paid
    # (Order#give_groups): out of the past, non-renewed, resigned and non-members
    # groups, and into the members group, its subscription groups and its
    # magazine tier's group (ReapplyGroups#apply). Without a members group
    # setting, it adds the subscription's groups alone.
    def apply_groups!(pricing = Pricing.new)
      return unless active?

      tier = pricing.magazine&.tiers&.find { _1.key == magazine_tier }
      given = [*chosen_group_ids, tier&.group_id].compact
      organisation = pricing.organisation
      ids = if organisation.members_group_id
              ReapplyGroups.new(organisation:, groups: pricing.tree, magazine_group_ids: pricing.magazine&.magazine_group_ids || [])
                           .apply(reader.group_ids, given)
            else
              (reader.group_ids - pricing.tree.friends_ids(given)) | given
            end
      # Not checking the rest of the reader's record: a gap in an old one
      # mustn't stop their payment being recorded.
      reader.group_ids = ids.uniq
    end

    def to_rule
      MemberSubscriptions::Subscription.new(id:, begins_on:, expires_on:, cancelled_on:, paid_on: order&.paid_on,
                                            order_id: order&.id, accounts_id: order&.accounts_id, choices:)
    end

    private

    def default_term
      self.begins_on ||= Date.current
      self.expires_on ||= Date.new(begins_on.year, 12, 31)
    end
  end
end
