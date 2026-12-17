require "bigdecimal"
require "bigdecimal/util"
require "date"
require "active_support"
require "i18n"
require "active_support/core_ext/date"
require "active_support/core_ext/object/blank"

require "radiant_membership_manager/version"

# Membership rules and Xero invoicing, kept free of Radiant and of any one
# organisation. The Rails engine that connects them to members, settings and
# the database comes later, once Radiant's Rails 8 extension API is settled.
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
require "radiant_membership_manager/branch_admin"
require "radiant_membership_manager/legacy/stnz_levels"
require "radiant_membership_manager/organisation"
require "radiant_membership_manager/financial_year"
require "radiant_membership_manager/xero/invoice_builder"
require "radiant_membership_manager/xero/payment_methods"
require "radiant_membership_manager/xero/sync"
require "radiant_membership_manager/order_payment"
require "radiant_membership_manager/admin_orders"
require "radiant_membership_manager/online_payments"
require "radiant_membership_manager/payment_notice"
require "radiant_membership_manager/products_notice"
require "radiant_membership_manager/member_subscriptions"
require "radiant_membership_manager/admin_subscriptions"
require "radiant_membership_manager/membership_pages"
