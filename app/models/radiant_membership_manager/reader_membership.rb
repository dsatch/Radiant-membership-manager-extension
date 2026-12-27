module RadiantMembershipManager
  # What a reader gains as a member, from the old lib/reader_mixin.rb
  # (Specialty Timbers' production branch; NZFFA's at bf0b6f3 differs in its
  # group shortcuts). The engine includes it in RadiantReader::Reader.
  #
  # Kept as before: a reader has subscriptions and their orders; every
  # reader is given the next member number when saved without one, and
  # member numbers are unique; the reader's name is "forename surname",
  # with no double spaces (Xero refuses them), or nil without both.
  #
  # Changed for any organisation:
  # - Only members, and people joining, need a first line of address, a
  #   city and a postcode, and only where there's a magazine to post (Dean,
  #   24 and 26 December 2026). Every reader used to.
  # - The member number is membership_id (NZFFA's sites called it
  #   nzffa_membership_id).
  # - Forename, surname and email aren't required twice: the reader gem
  #   already requires them, and the old site showed both messages.
  # - The special cases' meanings (life member and the like) and
  #   placeholder addresses come from the organisation's settings
  #   (Organisation#pricing_for and #placeholder_email?), not codes and a
  #   domain written into the code.
  # - The group shortcuts are secretary? and resigned?, from the settings.
  #   The old setters (is_secretary=1 from a form) aren't ported: the
  #   membership pages take only their own fields (17 Dec 2026), and roles
  #   are given on the group admin pages.
  #
  # Not ported here: has_many :adverts (the marketplace gem's), the Xero
  # contact (the radiant-xero gem's), the old identifiers list (the
  # members report's) and with_membership (Subscription.active).
  module ReaderMembership
    extend ActiveSupport::Concern

    included do
      # Set while they fill in the form to join (JoiningController).
      attr_accessor :joining

      has_many :membership_applications, class_name: "RadiantMembershipManager::MembershipApplication", foreign_key: :reader_id, dependent: :destroy
      has_many :subscriptions, class_name: "RadiantMembershipManager::Subscription", foreign_key: :reader_id
      has_many :orders, through: :subscriptions, class_name: "RadiantMembershipManager::Order"

      validates :post_line1, :post_city, :postcode, presence: true, if: :address_required?
      before_validation :assign_membership_id
      validates :membership_id, uniqueness: true
    end

    def name
      "#{forename} #{surname}".squeeze(" ") if forename.present? && surname.present?
    end

    # The reader's forms mark the address as needed too.
    def address_required?
      RadiantMembershipManager.organisation.magazine? && (joining || (persisted? && RegisteredGroup.member?(self))) ? true : false
    end

    # Saves the reader's new details with what the block does, all or
    # nothing, and one request at a time (with_lock refuses unsaved ones).
    def with_new_details
      transaction do
        self.class.unscoped.lock.find(id)
        save!
        yield
      end
    end

    def active_subscription(on = Date.current) = Subscription.active_subscription_for(self, on)
    def has_active_subscription?(on = Date.current) = !active_subscription(on).nil?
    def subscription_for_next_year(on = Date.current) = Subscription.next_year_subscription_for(self, on)
    def has_subscription_for_next_year?(on = Date.current) = !subscription_for_next_year(on).nil?

    # The unpaid subscription a member abandoned at the payment page, to
    # use again rather than start another (and another invoice in the accounts).
    def threatening_duplicate_subscription
      subscription = Subscription.most_recent_subscription_for(self)
      subscription unless subscription.nil? || subscription.paid?
    end

    def has_real_email_address? = !RadiantMembershipManager.organisation.placeholder_email?(email)

    # What the reader's special cases mean for pricing:
    # { life_member:, main_group_levy_waived:, group_levies_waived: }.
    def pricing = RadiantMembershipManager.organisation.pricing_for(special_cases)
    def life_member? = pricing[:life_member]

    def secretary? = in_setting_group?("membership.secretary_group_id")
    def resigned? = in_setting_group?("membership.resigned_group_id")

    private

    def in_setting_group?(key)
      id = ::Radiant::Config[key].to_s.strip
      !id.empty? && group_ids.include?(id.to_i)
    end

    def assign_membership_id
      return if membership_id.present?

      last = self.class.unscoped.where.not(membership_id: nil).maximum(:membership_id)
      self.membership_id = last ? last + 1 : 1
    end
  end
end
