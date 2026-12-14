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
- **Membership levels** (`Level`, `Levels`): levels and add-ons as records admins will manage, each with its name, a description of who it's for (such as "11 to 40 hectares planted"), price, Xero account codes, position and whether it's still offered. Unless the organisation switches membership levels on (`membership.features.levels?`), there's one level and members aren't asked to choose. A level no longer offered stays for subscriptions already on it, but new ones can't choose it. A set of levels is checked as a whole: unique keys, a name, a price of 0 or more, a Xero account code each, and at least one level on offer. `Legacy::StnzLevels` turns the levy settings and account codes Specialty Timbers prepared into level records, ready for when it starts charging members (it hasn't yet; its member database was inherited from NZFFA, and those subscriptions have no business size). The old code had no working account codes for the admin levy, so they must be given.
- **Magazine** (`Magazine`, `MagazineTier`), when the organisation switches it on (`membership.features.magazine?`): delivery tiers with a price per copy, Xero accounts and the reader group their subscribers join, starting as New Zealand, Australia and Rest of world. The organisation chooses how members pay (`membership.magazine.member_pricing`): `flat`, one copy at the members' price wherever they live; `tier`, they choose a tier and number of copies; or `optional`, as `tier` but only if they want it. Life members can get it free, and complimentary readers always do. With `membership.magazine.without_membership?`, people can also subscribe to the magazine alone, with no level or admin levy, priced by tier.
- **Branches** (`Branch`, `Branches`), when the organisation switches them on (`membership.features.branches?`): branches and action groups, each with a yearly levy, Xero accounts for the levy and for the admin levy of members whose main branch it is, and the reader group its members join. A member can belong to any number, with one main branch: each levy is charged, the main branch's is free for life members and paid branch life members, and action group levies never are. The admin levy goes to the main branch's admin accounts. Xero tracking names the branch or action group, in categories set in Settings ("Branch" and "Sub Group" to start). `Legacy::NzffaBranches` turns NZFFA's branch and action groups, with their levies and account codes, into these records.
- **Magazine deliveries report** (`MagazineDeliveries`), when the magazine is switched on: a CSV of everyone to post the magazine to, one row per active subscription that includes it, with the reader's id, member number, names, postal address (whole and in parts) and number of copies. Extra yes/no columns for reader groups come from `membership.reports.group_columns`, such as NZFFA's `indigenous_group_member = 209`. Ported from NZFFA's report; the file name now ends in `.csv`, and the member number's heading is `membership_id`.
- **Expiries report** (`Expiries`): a CSV of subscriptions that expired in the past year whose readers haven't renewed, with the reader's id, member number, expiry date, names, postal address, phone numbers, and (when the magazine is on) number of copies, plus the same group columns as the deliveries report. Ported from NZFFA's report; as before, cancelled and unpaid subscriptions count. The file name now ends in `.csv` and says it covers a year, and the member number's heading is `membership_id`.
- **Newsletter selection report** (`NewsletterSelection`): a CSV of the readers in one group, such as a newsletter's mailing list, who are also in any of some other groups, with their id, member number, names and email. The groups come from `membership.reports.newsletter_group_id` and `membership.reports.newsletter_target_group_ids`; the report is offered only when both are set. Ported from NZFFA's national newsletter report (groups 211, and 232, 237 and 255); the file name now has the date and ends in `.csv`, and the member number's heading is `membership_id`.
- **Payments report** (`Payments`): a CSV of every paid order, by order id, with the member number, subscription id, order id, amount, paid date and payment method. Refunds and no-charge orders are included, as before. Ported from NZFFA's payments report; the member number's heading is now `membership_id`, and the file name is dated (`nzffa_payments_2026-12-14.csv`) instead of carrying the time with colons.
- **Allocations report** (`Allocations`): a CSV of every line of every paid order, by order and line id, with the member number, subscription and order ids, the line's id, kind, description and amount, the paid date and payment method, and the subscription's dates. Ported from NZFFA's allocations report, less the old report's duplicate `subscription_begins_on` column; the member number's heading is now `membership_id`, and the file name is dated (`nzffa_allocations_2026-12-14.csv`).
- **Members report** (`Members`): a CSV of every reader with a membership status, with their id, member number, names, email, phone, mobile and fax, address parts, membership status, special cases (as entered, and a yes/no column for each in the special cases setting), bank account number, a yes/no column for each newsletter group, and the renewal email opt-out. The status is `member` (an active subscription), `non-renewed member` (a subscription expired last calendar year), `past member` (ever paid) or blank, worked out from subscriptions by the rules of NZFFA's "Re-apply subscription groups" button. Only a reader with an active subscription, or still in the past members, non-renewed members or a member-only group, has one; others, such as resigned members (staff take them out of those groups) and readers who were never members, are left out. The `identifiers` column lists the reader's groups among the secretaries' group and the groups below the member roles group. With branches switched on, it adds the active subscription's main branch, branch groups and the reader's action groups, each list led by the marketplace groups (`marketplace.member_group_ids`, the marketplace gem's setting) the subscription includes; with the magazine on, the reader's magazine groups. Ported from NZFFA's members report: its identifiers were 12 group ids in its code, of which direct debit, past members and the national newsletter now have their own columns and postal mail is left out; the file is comma-separated instead of tab-separated, the member number and Tree Grower headings are `membership_id` and `magazine_group_ids`, and the file name is dated.
- **Renewal opt-outs report** (`RenewalOptouts`): the members report for the readers who have asked not to get subscription renewal emails, without the opt-out column. Ported from NZFFA's report of members who opted out of renewal emails, with the same changes as the members report; the file name is dated (`nzffa_members_w_subscription_renewal_optout_2026-12-14.csv`).
- **Past members report** (`PastMembers`), when the subscriptions group is set: readers with no active subscription who are still in a member-only group (any group below the subscriptions group), with their id, member number, name, email, the expiry of their last subscription and those groups. Ported from NZFFA's report, whose 36 member-only group ids were in its code; the member number's heading is `membership_id`, and the file name is dated.
- **Account tags** (`AccountTags`): what `<r:hello_or_login/>`, `<r:hello_or_blank/>` and `<r:register/>` show. The first two greet a signed-in reader with links to their dashboard, account details and logout; signed out, the first links to log in or sign up and the second shows nothing. `<r:register/>` loads the registration form into the page. They moved here from the marketplace, as they link to this gem's pages; the names are unchanged. Two changes: the reader's name is escaped, so it shows exactly as typed, and the account links follow reader's `reader.preferences_path` setting. The wording is in the locale file. The engine registers them as Radius tags.
- **Donations** (`Donations`, `DonationReceipt`), when the organisation switches them on (`membership.features.donations?`): a member can add a contribution of any amount to the organisation's fund, charged as entered and never refunded, and ask for it to be treated as a donation. A paid donation gets an emailed receipt with the organisation's letterhead, the member's name and address, the amount and date, a signature, and the charity statement, all from Settings. Ported from NZFFA's research fund, with two fixes: the receipt shows dollars and cents, and any donation over 0 gets one; and receipts are only built through `Donations#receipt_for`, which checks one is due, so an order an admin creates already paid no longer sends a receipt without a donation.
- **Organisation settings** (`Organisation`): everything about the organisation comes from `membership.*` settings on Radiant's Settings screen: its name and short name, website, contact, sender, reply-to and back-office email addresses, postal address, phone, fax, tax label and number, charity statement, logo, currency, what member numbers are called, the secretaries' reader group (required: every organisation has one), parent groups for member roles, member-only (subscription) groups and newsletters (every group below each, at any depth, belongs to it, so an organisation names and arranges them as it likes), the past members and non-renewed members groups, the special cases staff enter on readers (as names and codes, such as Complimentary magazine = 102), the domain of placeholder email addresses for members without one, the card surcharge, the financial year end, and switches for the optional features (branches and action groups, the magazine, donations), all off by default. Each setting is checked: required ones can't be blank, and addresses, currency, percentages and dates must make sense. Secrets, such as the payment gateway key and Xero credentials, go in Rails' encrypted credentials instead, since every admin can see the Settings screen. Member-facing text is in `config/locales/radiant_membership_manager/en.yml`, filled in from these settings, so nothing names any one organisation.
- **Xero** (`Xero::InvoiceBuilder`, `Xero::PaymentMethods`): builds invoices with Xero's official `xero-ruby` SDK. Account codes come from the fees, not from the code.

Run the tests with `bundle install` and `bundle exec rake`. The Rails engine that connects these to members, settings and the database comes next, once Radiant's Rails 8 extension API is settled. Until then, the Rails 2.3 code is still on this branch for reference.
