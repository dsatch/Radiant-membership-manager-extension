# Radiant membership manager extension

Membership management for Radiant CMS, written for the [NZFFA](https://www.nzffa.org.nz) website and now run by the Specialty Timbers NZ site. It covers:

- reader subscriptions, renewals, levies and expiry reminders
- orders and online payment through PxPay (Windcave)
- branch and action-group administration for group secretaries
- synchronising payments and orders with Xero
- admin reports and printed subscription batches

Internally the gem is still called `radiant-nzffa-extension` and the extension class is `NzffaExtension`.

## Where this came from

Until December 2026 this code lived only inside the site repository, at `vendor/extensions/nzffa`. It was extracted with its full history (2015–2026) so it can be ported to Radiant on Rails 8 on its own. One PxPay sandbox credential that had been committed in a test file is replaced with `REDACTED` throughout the history.

Branches:

- **`production`** (default): the code the live Specialty Timbers NZ site runs, from the `production` branch of [Specialty-Timbers-NZ/nzffa](https://github.com/Specialty-Timbers-NZ/nzffa). This is the base for the port.
- **`master`**: the older October 2021 version from `master` of [nzffa/nzffa](https://github.com/nzffa/nzffa), kept for reference.

The code on each branch is unchanged from its source, apart from the gem details and this README.

## Requirements (current version)

- Radiant 1.1.4 (NZFFA fork, `with_rails_lts` branch) on Rails 2.3.18 LTS and Ruby 2.7.8
- [radiant-reader-extension](https://github.com/jomz/radiant-reader-extension): readers and groups
- a marketplace extension for adverts: [radiant-stnz_marketplace-extension](https://github.com/Specialty-Timbers-NZ/radiant-stnz_marketplace-extension) on the Specialty Timbers NZ site
- the `xeroizer` gem ([nzffa fork](https://github.com/nzffa/xeroizer), `rails_2_lts` branch), `httparty`, `spreadsheet`
- Xero OAuth settings in the site's `config/application.yml`, which the extension also writes refreshed tokens to
- PxPay settings, provided by the site

## Using it from the site

To load it from here instead of `vendor/extensions/nzffa`, put this in the site's `Gemfile`:

```ruby
gem "radiant-nzffa-extension", git: "https://github.com/dsatch/Radiant-membership-manager-extension.git"
```

## Porting plan

This is the largest site-specific extension (about 2,600 lines of Ruby, 76 views, 16 migrations). It's in wave 3 of the Rails 8 porting plan, after reader. Expected changes:

- move to the Rails 8 extension API, once [radiant/radiant#467](https://github.com/radiant/radiant/issues/467) is decided
- replace `xeroizer` with Xero's official `xero-ruby` SDK
- move PxPay to Windcave's current API
- convert HAML views to ERB, and the RSpec 1 and Cucumber tests to Minitest

## The `rails8` branch

The port is under way on the `rails8` branch, as a new gem, `radiant_membership_manager` (module `RadiantMembershipManager`), that any organisation can use. It starts with the parts that don't depend on Radiant or on reader: the membership rules and Xero invoicing, in plain Ruby under `lib/radiant_membership_manager`.

- **Fees** (`Fee`): one membership level per subscription, plus add-ons. An add-on can be optional (a marketplace listing) or required for everyone (an admin levy), and can be waived for life members. Each fee has its annual price and its Xero account codes for the current year and for payments in advance.
- **Pricing** (`PriceCalculator`, `Proration`): prices are scaled by how much of a year the term covers. `Proration::Quarterly` keeps NZFFA's and Specialty Timbers' quarter days (15 February, May, August and November); `Proration::Daily` counts days.
- **Upgrades** (`Upgrade`): the new subscription, less a credit for the unused part of the paid one.
- **Card surcharge** (`Surcharge`) and **financial year** (`FinancialYear`), both configurable.
- **Organisation settings** (`Organisation`): everything about the organisation comes from `membership.*` settings on Radiant's Settings screen: its name and short name, website, contact, sender, reply-to and back-office email addresses, postal address, phone, fax, tax label and number, charity statement, logo, currency, what member numbers are called, the domain of placeholder email addresses for members without one, the card surcharge, the financial year end, and switches for the optional features (branches and action groups, the magazine, donations), all off by default. Each setting is checked: required ones can't be blank, and addresses, currency, percentages and dates must make sense. Secrets, such as the payment gateway key and Xero credentials, go in Rails' encrypted credentials instead, since every admin can see the Settings screen. Member-facing text is in `config/locales/radiant_membership_manager/en.yml`, filled in from these settings, so nothing names any one organisation.
- **Xero** (`Xero::InvoiceBuilder`, `Xero::PaymentMethods`): builds invoices with Xero's official `xero-ruby` SDK. Account codes come from the fees, not from the code.

Run the tests with `bundle install` and `bundle exec rake`. The Rails engine that connects these to members, settings and the database comes next, once Radiant's Rails 8 extension API is settled. Until then, the Rails 2.3 code is still on this branch for reference.
