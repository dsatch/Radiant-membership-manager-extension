module RadiantMembershipManager
  # Whether people can register and subscribe yet (Dean, 24 December 2026).
  # On a site still being set up the pages would show an error, the
  # registration page after saving the person's account; they get a page
  # saying it isn't open instead.
  module OpenToPublic
    module_function

    # Closed by the reader's "Allow registration" setting, or until there's
    # a website address and an activation email to send. A secretary can
    # still register people, who need no activation email.
    def registration?(secretary: false)
      return false unless website?

      secretary || (::Radiant::Config["reader.allow_registration?"] != false && !RadiantReader::Message.functional("activation").nil?)
    end

    # Buying a subscription needs a level to buy.
    def subscriptions? = website? && LevelRecord.exists?(kind: "level", active: true)

    def website? = !RadiantMembershipManager.organisation.website.nil?
  end
end
