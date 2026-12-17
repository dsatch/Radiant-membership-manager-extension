module RadiantMembershipManager
  # What the membership pages do, for the engine to carry out: the
  # registration page (/membership/register, also /become-a-member), the
  # member's details page (/membership/details) and the page to update
  # them (/membership/update). Ported from MembershipController
  # (Specialty Timbers' production branch; NZFFA's at bf0b6f3 differs only
  # where noted). As before, the engine draws a page without the site's
  # layout when it's asked for by script (the <r:register/> tag's form).
  #
  # Records are passed in: the posted form, the reader's validation errors
  # (the engine builds the reader from `attributes` and validates it) and
  # the boxes ticked. What to save, which groups the reader is in and
  # where to go next come back as an Outcome.
  #
  # Changes, as decided on 17 December 2026:
  #
  # - The pages take only the form's own fields (FIELDS). The old pages
  #   saved any reader field posted, so a signed-in reader could, for
  #   example, post is_secretary=1 to join the secretaries group, or set
  #   their own special cases, member number or activation date.
  # - A secretary who registers someone goes on to the conference's page
  #   for registering a member only when there's a current conference and
  #   they're one of its registrars (see `register`'s next_for_secretary);
  #   otherwise back to the registration form, to register someone else.
  #   The old page always went to the conference's page, which failed
  #   without a conference and whose Edit links refuse non-registrars.
  # - The page new readers go to is the membership.after_signup_path
  #   setting, blank for their details page: Specialty Timbers' was page
  #   1284's address, NZFFA's the details page.
  # - New readers join the newsletter by its box on the form, which is
  #   ticked to start with (NewsletterChoices). Specialty Timbers' form had
  #   no box, and the page always subscribed them.
  # - The details page shows the subscription unless the
  #   membership.features.subscription_on_details? setting is off: NZFFA
  #   showed it, Specialty Timbers hid it.
  # - Its member number is labelled by the membership.member_id_label
  #   setting, where Specialty Timbers' said "Membership ID" and NZFFA's
  #   "Nzffa Membership".
  # - The secretary's notice says "successful", where the old one said
  #   "succesful".
  #
  # MembershipController#dashboard isn't ported: no route led to it (the
  # site's only catch-all route shows pages), and it would have failed, as
  # it never found the reader.
  module MembershipPages
    REGISTER_PATH = "/membership/register"
    DETAILS_PATH = "/membership/details/"
    UPDATE_PATH = "/membership/update"

    # The reader fields on the registration and update form.
    FIELDS = %w[forename surname phone mobile email password password_confirmation
                post_line1 post_line2 post_city post_province post_country postcode].freeze

    # The fields the details page lists, after the member number, in order.
    DETAIL_FIELDS = %w[email phone mobile fax organisation notes description post_line1 post_line2 region postcode
                       post_organisation post_city post_province post_country].freeze

    # render: :register or :update, to draw the form again (with errors);
    # redirect: a path. attributes: the reader fields to save. group_ids:
    # the reader's groups once saved, where they change. activate: the
    # reader is activated now (a secretary registered them); send_activation:
    # they're sent the activation email. notice: the flash message.
    Outcome = Data.define(:render, :redirect, :notice, :errors, :attributes, :group_ids, :activate, :send_activation) do
      def initialize(render: nil, redirect: nil, notice: nil, errors: [], attributes: nil, group_ids: nil, activate: false,
                     send_activation: false) = super
    end

    Details = Data.define(:member_id_label, :member_id, :rows, :subscription)

    # The reader fields from a posted form (params[:reader]), or nil when
    # the form's hidden "email" field was filled in, which only spam bots
    # do: the email address people see is the field named pdnlb. A blank
    # password is left out, as the old reader model ignored one: on the
    # update form that keeps the password, as the form says, and a new
    # reader needs one.
    def self.attributes(posted)
      posted = posted.to_h.transform_keys(&:to_s)
      return unless blank?(posted["email"])
      fields = posted.slice(*FIELDS).merge("email" => posted["pdnlb"])
      blank?(fields["password"]) ? fields.except("password", "password_confirmation") : fields
    end

    # Whether a reader is a secretary: in the secretaries group.
    def self.secretary?(group_ids, organisation) = group_ids.include?(organisation.secretary_group_id)

    # The registration page. posted: the form's reader fields, nil until
    # it's sent. signed_in and secretary: about whoever is signed in.
    # errors: the new reader's validation errors. ticked: the keys of the
    # newsletter boxes ticked (NewsletterChoices). next_for_secretary: where
    # a secretary goes once they've registered someone, nil for back here;
    # the conference gem gives its member search when there's a current
    # conference and the secretary is one of its registrars
    # (RadiantConference::RegistrarPages.invite_path).
    def self.register(posted, signed_in:, secretary:, organisation:, choices:, errors: [], ticked: [], next_for_secretary: nil)
      return Outcome.new(render: :register) if posted.nil?
      attributes = attributes(posted)
      return Outcome.new(redirect: REGISTER_PATH) if attributes.nil?
      # Someone signed in updates their own details instead.
      return Outcome.new(redirect: UPDATE_PATH) if signed_in && !secretary
      return Outcome.new(render: :register, errors:, attributes:) if errors.any?

      group_ids, newsletter = choices.update(:registration, [], ticked)
      if secretary
        name = "#{attributes['forename']} #{attributes['surname']}".squeeze(" ")
        Outcome.new(redirect: next_for_secretary || REGISTER_PATH, attributes: attributes.merge("clear_password" => attributes["password"]),
                    group_ids:, activate: true, notice: t(:registered_by_secretary, name:))
      else
        notice = [t(:thanks, **organisation.interpolations), newsletter && I18n.t("radiant_membership_manager.newsletter.#{newsletter}")]
        Outcome.new(redirect: organisation.after_signup_path || DETAILS_PATH, attributes:, group_ids:, send_activation: true,
                    notice: notice.compact.join(" "))
      end
    end

    # The update page, for the signed-in reader. group_ids: their groups.
    # The rest as for `register`. As before, it shows no message once saved.
    def self.update(posted, group_ids:, choices:, errors: [], ticked: [])
      return Outcome.new(render: :update) if posted.nil?
      attributes = attributes(posted)
      return Outcome.new(redirect: REGISTER_PATH) if attributes.nil?
      return Outcome.new(render: :update, errors:, attributes:) if errors.any?

      Outcome.new(redirect: DETAILS_PATH, attributes:, group_ids: choices.update(:account, group_ids, ticked).first)
    end

    # The details page. reader: its fields by name, as strings.
    def self.details(reader, organisation:)
      rows = DETAIL_FIELDS.map { |field| [field.split("_").map(&:capitalize).join(" "), reader[field]] }
      Details.new(member_id_label: organisation.member_id_label, member_id: reader["nzffa_membership_id"], rows:,
                  subscription: organisation.feature?(:subscription_on_details))
    end

    def self.t(key, **values) = I18n.t("radiant_membership_manager.registration.#{key}", **values)
    def self.blank?(value) = value.to_s.strip.empty?
    private_class_method :t, :blank?
  end
end
