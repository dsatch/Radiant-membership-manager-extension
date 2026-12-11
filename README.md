# Radiant membership manager extension

Membership management for the [NZFFA](https://www.nzffa.org.nz) website, built on Radiant CMS. It covers:

- reader subscriptions, renewals, levies and expiry reminders
- orders and online payment through PxPay (Windcave)
- branch and action-group administration for group secretaries
- synchronising payments and orders with Xero
- admin reports and printed subscription batches

Internally the gem is still called `radiant-nzffa-extension` and the extension class is `NzffaExtension`.

## Where this came from

Until December 2026 this code lived only in the site repository, at `vendor/extensions/nzffa` in [nzffa/nzffa](https://github.com/nzffa/nzffa). It was extracted with its full history (2015–2021) so it can be ported to Radiant on Rails 8 on its own. One PxPay sandbox credential that had been committed in a test file is replaced with `REDACTED` throughout the history.

The code is unchanged from the version the live site runs.

## Requirements (current version)

- Radiant 1.1.4 (NZFFA fork, `with_rails_lts` branch) on Rails 2.3.18 LTS and Ruby 2.7
- [radiant-reader-extension](https://github.com/jomz/radiant-reader-extension): readers and groups
- [radiant-nzffa_marketplace-extension](https://github.com/nzffa/radiant-nzffa_marketplace-extension): adverts
- the `xeroizer` gem ([nzffa fork](https://github.com/nzffa/xeroizer), `rails_2_lts` branch), `httparty`, `spreadsheet`
- Xero OAuth settings in the site's `config/application.yml`, which the extension also writes refreshed tokens to
- PxPay settings, provided by the site

## Using it from the site

To load it from here instead of `vendor/extensions/nzffa`, put this in the site's `Gemfile`:

```ruby
gem "radiant-nzffa-extension", git: "https://github.com/dsatch/Radiant-membership-manager-extension.git"
```

## Porting plan

This is the largest NZFFA-specific extension (about 2,900 lines of Ruby, 75 views, 13 migrations). It's in wave 3 of the Rails 8 porting plan, after reader. Expected changes:

- move to the Rails 8 extension API, once [radiant/radiant#467](https://github.com/radiant/radiant/issues/467) is decided
- replace `xeroizer` with Xero's official `xero-ruby` SDK
- move PxPay to Windcave's current API
- convert HAML views to ERB, and the RSpec 1 and Cucumber tests to Minitest
