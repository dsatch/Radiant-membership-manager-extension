# Radiant loads this itself before the gems; required here too so the
# gem can load on its own.
require "radiant/extension"

module RadiantMembershipManager
  # The membership manager as a Radiant extension (Rails engine). Its models
  # live under RadiantMembershipManager, on the old table names, so they
  # can't clash with Radiant's, the reader's or another extension's classes.
  #
  # The rules are the plain Ruby in lib/radiant_membership_manager; the
  # engine stores and finds what they work on. This first part has the
  # tables, models and settings; the member pages, admin pages, branch admin,
  # emails and the Xero sync follow.
  class Engine < Rails::Engine
    include Radiant::Extension
    isolate_namespace RadiantMembershipManager

    extension_name "Membership manager"
    description    "Member subscriptions, levels and levies, orders and " \
                   "online payment, branch administration, reports and " \
                   "Xero invoicing."
    version        RadiantMembershipManager::VERSION
    url            "https://github.com/dsatch/Radiant-membership-manager-extension"

    # Where the membership manager reaches into Radiant's and the reader's
    # classes. Every such use is listed here, so a change in either is found
    # in one place:
    # - RadiantReader::Reader gains a member's subscriptions, orders,
    #   checks and member number (ReaderMembership).
    # - Subscriptions belong to readers, and their groups are the reader's
    #   groups (RadiantReader::Group).
    # - The membership.* settings are added to Radiant's (Settings), with
    #   their checks, and their defaults stored by a migration.
    config.to_prepare do
      unless RadiantReader::Reader < RadiantMembershipManager::ReaderMembership
        RadiantReader::Reader.include(RadiantMembershipManager::ReaderMembership)
      end
      RadiantMembershipManager::Settings.register
    end
  end
end
