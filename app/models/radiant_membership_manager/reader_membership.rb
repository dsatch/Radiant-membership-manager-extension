module RadiantMembershipManager
  # What a reader gains as a member, from the old lib/reader_mixin.rb
  # (Specialty Timbers' production branch; NZFFA's at bf0b6f3 differs in its
  # group shortcuts). The engine includes it in RadiantReader::Reader.
  #
  # Kept as before: a reader has subscriptions and their orders; the
  # reader's name is "forename surname",
  # with no double spaces (Xero refuses them), or nil without both.
  #
  # Changed for any organisation:
  # - Only members need a first line of address, a city and a postcode, and
  #   only where the organisation's settings say so (address_required?;
  #   Dean, 24 and 31 December 2026). Every reader used to.
  # - A reader's id is their member number, unless the organisation has
  #   its own (membership.own_member_numbers?). Then it's membership_id
  #   (the old sites' nzffa_membership_id), and a reader saved without one
  #   is given the next (MemberNumbers), as every reader used to be. Pages
  #   and reports use member_number, which is one or the other.
  # - Forename, surname and email aren't required twice: the reader gem
  #   already requires them, and the old site showed both messages.
  # - The special cases (life member and the like) are records
  #   (SpecialCase), not codes written into the code, and placeholder
  #   addresses come from the settings (Organisation#placeholder_email?).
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
      # Set where a form asks for the address, as they're renewing or have
      # chosen the magazine.
      attr_accessor :address_needed

      has_many :membership_applications, class_name: "RadiantMembershipManager::MembershipApplication", foreign_key: :reader_id, dependent: :destroy
      has_many :subscriptions, class_name: "RadiantMembershipManager::Subscription", foreign_key: :reader_id
      has_many :reader_special_cases, class_name: "RadiantMembershipManager::ReaderSpecialCase", foreign_key: :reader_id, dependent: :destroy
      has_many :orders, through: :subscriptions, class_name: "RadiantMembershipManager::Order"

      validates :post_line1, :post_city, :postcode, presence: true, if: :address_required?
      validates :membership_id, uniqueness: true, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true, if: :membership_id_changed?
      # Set by the reader's admin page (Admin::ReaderSpecialCases).
      attr_accessor :special_case_ticks

      validate { special_case_ticks&.errors&.each { |message| errors.add(:base, message) } }
      after_save do
        # Once: a new reader is saved again as they're activated.
        ticks, self.special_case_ticks = special_case_ticks, nil
        ticks&.save!
      end
      before_save :assign_membership_id
      # Before its subscriptions and special cases go.
      before_destroy(prepend: true) { throw :abort if Paying.needed?(self) }
      before_destroy { MemberNumbers.keep(membership_id) }
    end

    # The first name and surname, or else the name that's stored, as for an
    # administrator who never gave them separately (Dean, 28 December 2026).
    # When a one-word name is saved, the reader extension makes it both.
    def name
      one_word = forename == surname && self[:name] == forename
      return "#{forename} #{surname}".squeeze(" ") if forename.present? && surname.present? && !one_word

      self[:name].presence || [forename, surname].compact_blank.join(" ").presence
    end

    # The number members, invoices and reports use: the organisation's own,
    # or their reader id (membership.own_member_numbers?; Dean, 27 December
    # 2026).
    def member_number = MemberNumbers.own? ? membership_id : id

    # Someone from before the organisation had its own numbers gets one
    # with their next subscription, as it's printed on the invoice.
    def number_member!
      update_columns(membership_id: MemberNumbers.next) if MemberNumbers.own? && membership_id.blank?
    end

    class_methods do
      # The reader with a number someone has typed, or nil.
      def find_by_member_number(number)
        return unless number.to_s.strip.match?(/\A\d+\z/)

        find_by((MemberNumbers.own? ? :membership_id : :id) => number.to_s.strip.to_i)
      end
    end

    # A postal address needs these.
    ADDRESS = %i[post_line1 post_city postcode].freeze

    def address_missing? = ADDRESS.any? { self[_1].blank? }

    # The reader's forms mark the address as needed too. It's needed to
    # join, or renew (Organisation#address_from_everyone?). After that a
    # member who has one can't take it away, and one who hasn't can still
    # save their other details (Dean, 31 December 2026).
    def address_required?
      return true if address_needed

      organisation = RadiantMembershipManager.organisation
      return organisation.address_from_everyone? if joining
      return false if new_record? || ADDRESS.any? { attribute_in_database(_1).blank? }

      (organisation.address_from_everyone? && RegisteredGroup.member?(self)) ||
        (organisation.address_to_post_to? && !active_subscription&.magazine_choice.nil?)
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

    # The special cases that count on a day, by name.
    def special_cases_on(date = Date.current) = special_case_ticks_on(date).map(&:special_case)
    def special_case_ticks_on(date) = reader_special_cases.includes(:special_case).select { _1.on?(date) }.sort_by { _1.special_case.name.downcase }

    # The reader who pays for them on a day, if it's somebody else.
    def payer_on(date = Date.current) = Paying.payer_of(self, date)

    def secretary? = in_setting_group?("membership.secretary_group_id")
    def resigned? = in_setting_group?("membership.resigned_group_id")

    private

    def in_setting_group?(key)
      id = ::Radiant::Config[key].to_s.strip
      !id.empty? && group_ids.include?(id.to_i)
    end

    def assign_membership_id
      self.membership_id ||= MemberNumbers.next if MemberNumbers.own?
    end
  end
end
