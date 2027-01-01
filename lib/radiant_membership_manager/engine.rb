# Radiant loads this itself before the gems; required here too so the
# gem can load on its own.
require "radiant/extension"
require "radiant_membership_manager/editor_forms"

module RadiantMembershipManager
  # The membership manager as a Radiant extension (Rails engine). Its models
  # live under RadiantMembershipManager, on the old table names, so they
  # can't clash with Radiant's, the reader's or another extension's classes.
  #
  # The rules are the plain Ruby in lib/radiant_membership_manager; the
  # engine stores and finds what they work on. So far it has the tables,
  # models, settings, and the membership, subscription and online payment
  # pages, the admin pages and the group admin pages.
  class Engine < Rails::Engine
    include Radiant::Extension
    isolate_namespace RadiantMembershipManager

    extension_name "Membership manager"
    description    "Member subscriptions, levels and levies, orders and " \
                   "online payment, group administration and " \
                   "reports."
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
    # - The member pages are the reader's (RadiantReader::ApplicationController):
    #   its signed-in reader, sign-in checks and layout setting. Registering,
    #   contact details and the account page are the reader's own, which it
    #   adds to (MemberAccounts and the account regions).
    # - The routes go ahead of Radiant's, mounted at the root from here.
    # - Its settings and admin pages are added to the reader's admin
    #   (RadiantReader::Regions and the Readers tab).
    # - RadiantReader::Group takes its levy with it when it's deleted.
    # - RadiantReader::Membership keeps a reader from being both a friend and
    #   a member of a group (GroupFriends), or both registered and a member
    #   (RegisteredGroup), and Reader#activate! puts people who registered
    #   themselves in their groups.
    # - RadiantReader::Message gains the messages group admins write
    #   (GroupAdminMessage) and the unsubscribe link in newsletters, and their
    #   groups are on the account page.
    # - Page gains the membership tags (PageTags), and isn't cached once a
    #   tag has greeted a member.
    # - Only administrators change a page's secretary and group admin
    #   fields (Admin::AccessFieldLimits, on the page and page field
    #   controllers).
    # - The access denied page links to the subscriptions page.
    # - Online payments go through the payment provider extension the
    #   membership.payment_provider setting names (OnlinePayments).
    # - Orders go to the accounting system whose extension is installed,
    #   if one is (Accounting).

    # The guided setup's script.
    initializer "radiant_membership_manager.assets" do |app|
      app.config.assets.paths << root.join("app/javascript")
    end

    initializer "radiant_membership_manager.importmap", before: "importmap" do |app|
      app.config.importmap.paths << root.join("config/importmap.rb")
      app.config.importmap.cache_sweepers << root.join("app/javascript")
    end

    # The membership pages' routes go ahead of Radiant's, since Radiant's
    # last route serves every other address as a page, as the reader's do.
    initializer "radiant_membership_manager.routes" do |app|
      app.routes.prepend do
        RadiantMembershipManager::AdminRoutes.draw(self)
        mount RadiantMembershipManager::Engine, at: "/", as: :membership_manager
      end
    end

    # The membership admin pages are in the reader's tab, as before (Dean,
    # 21 December 2026); each is added as it's ported. Setup is first (Dean,
    # 27 December 2026).
    nav "Readers" do |tab|
      tab.add_item "Setup", "/admin/readers/setup", before: "Readers"
      # Radiant's Readers tab links to its first item. It still goes to the
      # list of readers, which not only administrators can open.
      tab.define_singleton_method(:first) { |*count| count.empty? ? self["Readers"] || super() : super(*count) }
      tab.add_item "Applications", "/admin/readers/applications"
      tab.add_item "Special cases", "/admin/readers/special_cases"
      tab.add_item "Subscriptions", "/admin/subscriptions"
      tab.add_item "Orders", "/admin/orders"
      tab.add_item "Products", "/admin/products"
      tab.add_item "Reports", "/admin/reports"
      tab.add_item "Print Subscriptions", "/admin/subscriptions/batches_to_print"
    end

    # For the group admin pages' Excel downloads.
    initializer "radiant_membership_manager.mime_types" do
      Mime::Type.register("application/vnd.ms-excel", :xls) unless Mime[:xls]
    end

    # Payments go through the provider the setting names, read when a
    # payment starts.
    initializer "radiant_membership_manager.online_payments" do
      RadiantMembershipManager::OnlinePayments.choice = -> { ::Radiant::Config["membership.payment_provider"] }
    end

    config.to_prepare do
      unless RadiantReader::Reader < RadiantMembershipManager::ReaderMembership
        RadiantReader::Reader.include(RadiantMembershipManager::ReaderMembership)
      end
      RadiantReader::Reader.prepend(RegisteredGroup::Confirming) unless RadiantReader::Reader < RegisteredGroup::Confirming
      RadiantReader::Group.include(GroupLevy::Deleted) unless RadiantReader::Group < GroupLevy::Deleted
      RadiantReader::Membership.include(GroupFriends::Memberships) unless RadiantReader::Membership < GroupFriends::Memberships
      RadiantReader::Membership.include(RegisteredGroup::Memberships) unless RadiantReader::Membership < RegisteredGroup::Memberships
      RadiantReader::Message.prepend(GroupAdminMessage) unless RadiantReader::Message < GroupAdminMessage
      ::Page.include(PageTags) unless ::Page < PageTags
      ::Page.prepend(PageTags::Caching) unless ::Page < PageTags::Caching
      GroupAdminTextFilter # so it's among Radiant's text filters
      RadiantMembershipManager::Settings.register
      RadiantMembershipManager::Engine.add_admin_regions
      EditorForms.add
    end

    # The membership settings on the reader's settings page, after its own
    # (Dean, 21 December 2026), with their helper; a group's levy on its
    # edit page, as before.
    ADMIN_REGIONS = [
      # A reader's own account page: how to become a member or where
      # they've got to, and their subscription and invoices, before their
      # contact details (Dean, 26 December 2026), which have their member
      # number; and the groups they administer after their groups.
      [:account, :dashboard, :contact_details, "radiant_membership_manager/accounts/member_number", {}],
      [:account, :dashboard, :main, "radiant_membership_manager/accounts/joining", { before: "radiant_reader/dashboard/contact_details" }],
      [:account, :dashboard, :main, "radiant_membership_manager/accounts/subscription", { before: "radiant_reader/dashboard/contact_details" }],
      [:account, :dashboard, :main, "radiant_membership_manager/accounts/paying", { before: "radiant_reader/dashboard/contact_details" }],
      [:account, :dashboard, :main, "radiant_membership_manager/dashboard/administered_groups", { after: "radiant_reader/dashboard/groups" }],
      # Registering has the newsletter box, which is also with the contact
      # details.
      [:account, :new, :main, "radiant_membership_manager/accounts/registration_intro", { before: "preamble" }],
      [:account, :new, :form, "radiant_membership_manager/accounts/newsletter_boxes", { before: "buttons" }],
      [:account, :edit_profile, :profile_form, "radiant_membership_manager/accounts/newsletter_boxes", { before: "edit_shareability" }],
      # The way to join or renew, for someone turned away from a page.
      [:account, :not_allowed, :access, "radiant_membership_manager/access/membership", {}],
      [:reader_configuration, :edit, :form, "radiant_membership_manager/admin/settings/edit", { after: "edit_sender" }],
      [:reader_configuration, :show, :settings, "radiant_membership_manager/admin/settings/show", {}],
      [:page, :edit, :extended_metadata, "radiant_membership_manager/admin/pages/access_fields_note", {}],
      [:group, :edit, :form, "radiant_membership_manager/admin/groups/levy", { after: "edit_group" }],
      # The reader's membership fields, subscriptions and orders, and the
      # ID and member number columns, as before.
      [:reader, :edit, :form, "radiant_membership_manager/admin/readers/form_additions", { after: "edit_notes" }],
      [:reader, :edit, :form_bottom, "radiant_membership_manager/admin/readers/form_bottom_additions", { before: "edit_timestamp" }],
      [:reader, :index, :thead, "radiant_membership_manager/admin/readers/ids_ths", { before: "title_header" }],
      [:reader, :index, :tbody, "radiant_membership_manager/admin/readers/ids_tds", { before: "title_cell" }],
      # NZFFA's group page: the way to the group's pages and a table of its
      # members, in place of the reader extension's boxes, which list every
      # page and every reader.
      [:group, :show, :main, "radiant_membership_manager/admin/groups/existing_pages", {}],
      # Its friends group, or the button to add one.
      [:group, :show, :main, "radiant_membership_manager/admin/groups/friends", {}],
      [:group, :show, :main, "radiant_membership_manager/admin/groups/members", {}]
    ].freeze

    # The reader extension's group page parts NZFFA's page left out.
    REMOVED_REGIONS = [[:group, :show, :main, "pages"], [:group, :show, :main, "members"],
                       [:group, :show, :footer, "notes"], [:group, :show, :footer, "javascript"]].freeze

    def self.add_admin_regions(admin = ::Radiant::AdminUI.instance)
      RadiantReader::Regions.install(admin)
      ADMIN_REGIONS.each do |set, view, region, partial, options|
        regions = admin.public_send(set).public_send(view)
        regions.add(region, partial, options) unless regions[region].include?(partial)
      end
      REMOVED_REGIONS.each { |set, view, region, partial| admin.public_send(set).public_send(view)[region].delete(partial) }
      [RadiantReader::Admin::ReadersController, RadiantReader::Admin::GroupsController].each do |pages|
        pages.helper(RadiantMembershipManager::Admin::ReaderPagesHelper, RadiantMembershipManager::SubscriptionsHelper)
      end
      accounts = RadiantReader::AccountsController
      accounts.prepend(MemberAccounts) unless accounts < MemberAccounts
      accounts.helper(RadiantMembershipManager::MembershipHelper, RadiantMembershipManager::SubscriptionsHelper,
                      RadiantMembershipManager::PricingHelper)
      limits = RadiantMembershipManager::Admin::AccessFieldLimits
      { ::Admin::PagesController => limits::Pages, ::Admin::PageFieldsController => limits::Fields }.each do |pages, limit|
        pages.include(limit) unless pages < limit
      end
      add_delivery_options
      controller = RadiantReader::Admin::ReaderConfigurationController
      controller.helper(RadiantMembershipManager::Admin::SettingsHelper)
      controller.prepend(RadiantMembershipManager::Admin::SetupTablesUpdate) unless controller < RadiantMembershipManager::Admin::SetupTablesUpdate
      readers = RadiantReader::Admin::ReadersController
      readers.prepend(RadiantMembershipManager::Admin::FriendTicks) unless readers < RadiantMembershipManager::Admin::FriendTicks
      readers.prepend(RadiantMembershipManager::Admin::ReaderSpecialCases) unless readers < RadiantMembershipManager::Admin::ReaderSpecialCases
      readers.helper(RadiantMembershipManager::Admin::SpecialCasesHelper)
      groups = RadiantReader::Admin::GroupsController
      groups.prepend(RadiantMembershipManager::Admin::GroupLevyUpdate) unless groups < RadiantMembershipManager::Admin::GroupLevyUpdate
    end

    # NZFFA's delivery options on a message's page (MessageRecipients),
    # through the reader extension's hook, each offered when its settings
    # allow and sending to the readers its rules give, as before: after
    # "Selected groups...", and saying "No readers matched the given
    # targetting rules" when one finds no one (Dean, 21 December 2026).
    def self.add_delivery_options
      RadiantMembershipManager::MessageRecipients::OPTIONS.each do |option|
        RadiantReader::Admin::MessagesController.add_delivery_option(
          option, label: "radiant_membership_manager.messages.#{option}", after_selected_groups: true,
                  none_found: "radiant_membership_manager.messages.target_selection_was_empty",
                  offered: ->(_message) { MessageRecipients.new(organisation: RadiantMembershipManager.organisation).options.include?(option) }
        ) do |message, groups|
          message.to_newsletter_subscribers = option == "newsletter_and_selected_groups"
          today = Date.current
          ids = MessageRecipients.new(organisation: RadiantMembershipManager.organisation)
                                 .call(option, ReportData.members(on: today), groups.map(&:id), on: today).map(&:id)
          readers = RadiantReader::Reader.where(id: ids).index_by(&:id)
          ids.uniq.filter_map { readers[_1] }
        end
      end
    end
  end
end
