source "https://rubygems.org"

gemspec name: "radiant_membership_manager"

# Radiant on Rails 8, from the fork's integration branch (upstream rails8
# plus the fork's open pull requests; see its .integration/README.md), and
# the reader and layouts gems' rails8 branches. None is on rubygems.org as
# a Rails 8 gem yet. To use a local checkout of Radiant instead:
# bundle config set --local local.radiant ../radiant
gem "radiant", github: "dsatch/radiant", branch: "integration"
gem "radiant_reader", github: "dsatch/radiant-reader-extension", branch: "rails8"
gem "radiant_layouts", github: "dsatch/radiant-share-layouts-extension", branch: "rails8"
gem "sqlite3", ">= 2.1"

gem "minitest", "~> 5.25"
gem "rake"

# The tests compare the new ERB pages with the old Haml ones (in legacy/).
gem "haml", "~> 6.3", require: false
