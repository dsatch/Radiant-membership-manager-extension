module RadiantMembershipManager
  # Someone's application to join, where the organisation approves its
  # members (membership.new_members_need_approval?; Dean, 26 December
  # 2026). Administrators decide it in Readers → Applications. It's kept
  # once it's decided, with who decided it and when.
  #
  # Approving makes them a member only where the organisation doesn't take
  # payments on the website: it makes their subscription (Enrolment),
  # counted as paid at once if it costs nothing, and otherwise invoiced.
  # Where it does, they're then asked to choose their subscription and pay.
  class MembershipApplication < ActiveRecord::Base
    belongs_to :reader, class_name: "RadiantReader::Reader"
    belongs_to :decided_by, class_name: "::User", optional: true

    validates :reason, presence: true
    validate do
      rules = RadiantMembershipManager.organisation.rules_path
      errors.add(:base, :rules, message: I18n.t("radiant_membership_manager.joining.agree_first")) if new_record? && rules && !agreed_to_rules
    end

    scope :pending, -> { where(approved: nil).order(:created_at, :id) }
    scope :decided, -> { where.not(approved: nil).order(decided_at: :desc, id: :desc) }

    def self.latest_for(reader) = where(reader_id: reader.id).order(id: :desc).first

    def pending? = approved.nil?
    def declined? = approved == false

    # Approved, and they haven't subscribed since.
    def waiting_to_subscribe? = approved? && !Subscription.where(reader_id:, created_at: decided_at..).exists?

    # Approves it, giving the subscription made, or nil where they'll
    # choose their own. amount: what they're charged, if not the price.
    def approve!(by:, level: nil, amount: nil)
      with_lock do
        return unless pending?

        payments = RadiantMembershipManager.organisation.take_payments?
        subscription = reader.active_subscription || Enrolment.new(reader).join(level:, amount:) unless payments
        update!(approved: true, decided_at: Time.current, decided_by: by)
        subscription
      end
    end

    def decline!(by:, reason: nil)
      with_lock do
        return unless pending?

        update!(approved: false, decided_at: Time.current, decided_by: by, decline_reason: reason.presence)
      end
    end
  end
end
