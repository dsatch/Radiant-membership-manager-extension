module RadiantMembershipManager
  # The newsletter and non-members boxes on the reader forms, for the
  # engine to show and save. Ported from UpdateReaderNewsletterPreferences
  # (Specialty Timbers' production branch, and NZFFA's at bf0b6f3, which
  # had three newsletters), with two groups from settings, as Dean
  # decided:
  #
  # - the newsletter group, which readers opt in to: messages go to any
  #   groups chosen with "subscribed to newsletter";
  # - the non-members group, for registered readers who haven't joined,
  #   which they leave when they do.
  #
  # The registration form shows both, ticked. A reader's account settings
  # and the branch admin edit page show only the newsletter, and the
  # admin reader page both. A box whose
  # group isn't set isn't shown.
  class NewsletterChoices
    FORMS = { registration: %i[newsletter non_members], account: %i[newsletter], admin: %i[newsletter non_members],
              branch_admin: %i[newsletter] }.freeze

    # key: :newsletter or :non_members.
    Box = Data.define(:key, :group_id, :ticked)

    attr_reader :organisation

    def initialize(organisation:)
      @organisation = organisation
    end

    # The boxes on a form (:registration, :account or :admin), ticked for
    # the groups the reader is in. A new reader (group_ids nil) has every
    # box ticked.
    def boxes(form, group_ids = nil)
      FORMS.fetch(form).filter_map do |key|
        id = group_id(key)
        Box.new(key:, group_id: id, ticked: group_ids.nil? || group_ids.include?(id)) if id
      end
    end

    # A reader's groups once a form is saved: each box on it adds its group
    # if ticked and removes it if not, as before. Groups whose box isn't on
    # the form are left alone, so saving account settings never takes a
    # reader out of the non-members group. ticked: the keys of the ticked
    # boxes. Returns the groups and, as before, a notice when the
    # newsletter box changed: :subscribed or :unsubscribed, else nil.
    def update(form, group_ids, ticked)
      notice = nil
      ids = boxes(form, group_ids).reduce(group_ids) do |acc, box|
        want = ticked.include?(box.key)
        next acc if want == box.ticked
        notice = want ? :subscribed : :unsubscribed if box.key == :newsletter
        want ? acc | [box.group_id] : acc - [box.group_id]
      end
      [ids, notice]
    end

    private

    def group_id(key) = key == :newsletter ? organisation.newsletter_group_id : organisation.non_members_group_id
  end
end
