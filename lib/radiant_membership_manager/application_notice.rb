module RadiantMembershipManager
  # The office's email when someone applies to join (Dean, 26 December
  # 2026): who they are, why they'd like to join, and where to decide it.
  # It goes to the back-office addresses in Settings.
  class ApplicationNotice
    attr_reader :organisation, :name, :email, :phones, :address, :reason, :url

    def self.for(application, organisation: RadiantMembershipManager.organisation)
      reader = application.reader
      new(organisation:, name: reader.name, email: reader.email, phones: [reader.phone, reader.mobile], address: (reader.postal_address.to_s if reader.post_line1.present?).to_s,
          reason: application.reason, url: MemberLinks.admin_url("readers/applications/#{application.id}"))
    end

    def initialize(organisation:, name:, email:, reason:, url:, phones: [], address: "")
      @organisation, @name, @email, @reason, @url, @address = organisation, name, email, reason, url, address
      @phones = phones.compact.map(&:strip).reject(&:empty?)
    end

    def to = organisation.back_office_emails
    def from = organisation.sender
    def subject = text("subject", name:)

    def body
      [text("intro", name:), "", text("name", name:), text("email", email:),
       (text("phone", phone: phones.join(", ")) if phones.any?), (text("address", address:) unless address.strip.empty?),
       "", text("reason"), reason, "", text("decide"), url].compact.join("\n") + "\n"
    end

    private

    def text(key, **values) = I18n.t("radiant_membership_manager.application_notice.#{key}", **organisation.interpolations, **values)
  end
end
