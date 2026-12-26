module RadiantMembershipManager
  # What the membership manager adds to the reader's registration, contact
  # details and account pages (RadiantReader::AccountsController), which it
  # once had its own versions of (Dean, 26 December 2026): the newsletter
  # boxes, secretaries registering people, and the site not being open yet.
  # The engine prepends it there; what the pages show is in the regions the
  # engine adds.
  #
  # As decided on 17 December 2026:
  # - A secretary who registers someone goes on to the conference's page
  #   for registering a member only when there's a current conference and
  #   they're one of its registrars (RadiantMembershipManager.
  #   next_for_secretary); otherwise back to the form, to register someone
  #   else.
  # - The page new readers go to is the membership.after_signup_path
  #   setting; blank, it's the reader's own, which says to check for the
  #   activation email.
  # - New readers join the newsletter by its box on the form, which is
  #   ticked to start with (NewsletterChoices), once they've confirmed
  #   their email address, when they join the Registered group too
  #   (RegisteredGroup; Dean, 26 December 2026).
  module MemberAccounts
    protected

    # Closed until the site is ready for people to register, though a
    # secretary may still register them.
    def registration_open? = OpenToPublic.registration?(secretary: may_register_others?)

    def registration_closed
      expires_now
      render "radiant_membership_manager/membership/closed", status: :forbidden
    end

    def may_register_others? = !!current_reader&.secretary?

    # Everyone who registers themselves confirms their email address,
    # whatever reader.require_confirmation? says, as before.
    def confirm_registration? = !may_register_others?

    # Only for someone a secretary registers, as before.
    def keep_first_password? = may_register_others?

    def registered(reader)
      if may_register_others?
        reader.update!(activated_at: Time.current) # without the welcome messages, as before
        RegisteredGroup.add(reader)
        flash[:notice] = t("radiant_membership_manager.registration.registered_by_secretary", name: reader.name)
        redirect_to RadiantMembershipManager.next_for_secretary(current_reader) || registration_path
      else
        flash[:notice] = t("radiant_membership_manager.registration.thanks", **RadiantMembershipManager.organisation.interpolations)
        super
      end
    end

    def registered_path = RadiantMembershipManager.organisation.after_signup_path || super

    # The newsletter boxes too, when the form had them: the sign-in details
    # form doesn't, and mustn't unsubscribe anyone. Until someone confirms
    # their email address, their choice is only remembered.
    def apply_groups(reader)
      super
      confirming = reader.new_record? ? confirm_registration? : !reader.newsletter_on_confirming.nil?
      if confirming
        reader.newsletter_on_confirming = helpers.ticked_newsletter_boxes.include?(:newsletter) if reader.new_record? || params.key?(:newsletter_boxes)
        return
      end
      return unless params.key?(:newsletter_boxes)

      form = reader.new_record? ? :registration : :account
      choices = NewsletterChoices.new(organisation: RadiantMembershipManager.organisation)
      reader.group_ids = choices.update(form, reader.group_ids, helpers.ticked_newsletter_boxes).first
    end
  end
end
