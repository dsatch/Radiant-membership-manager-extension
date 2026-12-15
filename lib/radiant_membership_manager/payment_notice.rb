module RadiantMembershipManager
  # The office's email when a member pays online: a new member's first
  # paid order, or a renewal (OrderPayment.online_notice says which).
  # Ported from NZFFA's BackOfficeMailer#new_member_paid_registration and
  # #member_renewed_online and their views (bf0b6f3). They go to the
  # back-office addresses in Settings, from the sender, where the old ones
  # went to and from admin@nzffa.org.nz.
  class PaymentNotice
    KINDS = %i[new_member_paid_registration member_renewed_online].freeze

    attr_reader :organisation, :kind, :name, :membership_id, :address

    # The name, member number and address lines every back-office email
    # shows, as the old views did.
    def self.details(organisation, name:, membership_id:, address:)
      [I18n.t("radiant_membership_manager.back_office.details.name", name:),
       I18n.t("radiant_membership_manager.back_office.details.member_id", **organisation.interpolations, membership_id:),
       I18n.t("radiant_membership_manager.back_office.details.address", address:)]
    end

    def initialize(organisation:, kind:, name:, membership_id:, address:)
      raise ArgumentError, "kind must be one of #{KINDS.join(', ')}" unless KINDS.include?(kind)

      @organisation, @kind, @name, @membership_id, @address = organisation, kind, name, membership_id, address
    end

    def to = organisation.back_office_emails
    def from = organisation.sender

    def subject
      I18n.t("radiant_membership_manager.back_office.subjects.#{kind}", **organisation.interpolations, membership_id:)
    end

    # The plain-text body, laid out as the old views were.
    def body
      intro = I18n.t("radiant_membership_manager.back_office.#{kind}", **organisation.interpolations)
      "#{[intro, '', *self.class.details(organisation, name:, membership_id:, address:)].join("\n")}\n"
    end
  end
end
