require "bigdecimal"
require "bigdecimal/util"
require "date"
require "active_support"
require "i18n"
require "active_support/core_ext/date"
require "active_support/core_ext/object/blank"

require "radiant_membership_manager/version"

# Membership rules and Xero invoicing, kept free of Radiant and of any one
# organisation, and the Rails engine that connects them to members, settings
# and the database inside Radiant. The old extension stays in legacy/ until
# the port is done, as the source the tests compare against.
module RadiantMembershipManager
  class Error < StandardError; end

  # The member-facing text, for I18n.load_path.
  LOCALE_FILES = Dir[File.expand_path("../config/locales/radiant_membership_manager/*.yml", __dir__)].freeze

  # Rounds to cents, as every amount on an order is.
  def self.amount(value)
    BigDecimal(value.to_s).round(2)
  end
end

require "radiant_membership_manager/term"
require "radiant_membership_manager/proration"
require "radiant_membership_manager/fee"
require "radiant_membership_manager/product"
require "radiant_membership_manager/line"
require "radiant_membership_manager/order_draft"
require "radiant_membership_manager/surcharge"
require "radiant_membership_manager/price_calculator"
require "radiant_membership_manager/upgrade"
require "radiant_membership_manager/levels"
require "radiant_membership_manager/magazine"
require "radiant_membership_manager/groups"
require "radiant_membership_manager/subscription_groups"
require "radiant_membership_manager/legacy/nzffa_subscription_groups"
require "radiant_membership_manager/donations"
require "radiant_membership_manager/account_tags"
require "radiant_membership_manager/reports"
require "radiant_membership_manager/magazine_deliveries"
require "radiant_membership_manager/expiries"
require "radiant_membership_manager/newsletter_selection"
require "radiant_membership_manager/payments"
require "radiant_membership_manager/allocations"
require "radiant_membership_manager/members"
require "radiant_membership_manager/renewal_optouts"
require "radiant_membership_manager/past_members"
require "radiant_membership_manager/reapply_groups"
require "radiant_membership_manager/newsletter_choices"
require "radiant_membership_manager/message_recipients"
require "radiant_membership_manager/group_admin"
require "radiant_membership_manager/legacy/stnz_levels"
require "radiant_membership_manager/organisation"
require "radiant_membership_manager/financial_year"
require "radiant_membership_manager/xero/invoice_builder"
require "radiant_membership_manager/xero/payment_methods"
require "radiant_membership_manager/xero/sync"
require "radiant_membership_manager/order_payment"
require "radiant_membership_manager/admin_orders"
require "radiant_membership_manager/admin_reports"
require "radiant_membership_manager/online_payments"
require "radiant_membership_manager/payment_notice"
require "radiant_membership_manager/application_notice"
require "radiant_membership_manager/products_notice"
require "radiant_membership_manager/member_subscriptions"
require "radiant_membership_manager/admin_subscriptions"
require "radiant_membership_manager/renewal_reminders"
require "radiant_membership_manager/membership_pages"

module RadiantMembershipManager
  # The membership manager's tables keep their old names (subscriptions,
  # orders, ...), so existing sites keep their data (Dean, 21 Dec 2026).
  # Defined before the engine's isolate_namespace, which would otherwise
  # prefix them radiant_membership_manager_.
  def self.table_name_prefix = ""

  # The organisation, from its settings as they are now. Unlike
  # Organisation.from_settings it doesn't refuse settings that are missing
  # or wrong (a new site has none yet); the Settings screen checks them.
  def self.organisation = Organisation.new(Settings.values)

  class << self
    # Where a secretary who has just registered someone goes next, given
    # the secretary: another extension can set this, and answer nil for
    # back to the registration form. The conference extension sends its
    # registrars to its member search.
    attr_writer :next_for_secretary

    def next_for_secretary(secretary) = @next_for_secretary&.call(secretary)
  end
end

# The engine only loads inside a Rails app (Radiant); the rules above work
# without Rails.
if defined?(Rails::Engine)
  require "radiant_reader"
  require "radiant_membership_manager/settings"
  require "radiant_membership_manager/admin_routes"
  require "radiant_membership_manager/engine"
end
