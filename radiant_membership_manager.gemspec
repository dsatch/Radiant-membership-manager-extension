require_relative "lib/radiant_membership_manager/version"

Gem::Specification.new do |spec|
  spec.name        = "radiant_membership_manager"
  spec.version     = RadiantMembershipManager::VERSION
  spec.authors     = [ "Dean Satchell", "Robert Guthrie", "Craig Ambrose", "Benny Degezelle" ]
  spec.homepage    = "https://github.com/dsatch/Radiant-membership-manager-extension"
  spec.summary     = "Membership subscriptions, orders and Xero invoicing for Radiant CMS."
  spec.description = "Descended from the NZFFA and Specialty Timbers NZ membership extension, " \
                     "rewritten so any organisation can use it: levels, add-ons and prices are " \
                     "configured, not written into the code."
  spec.license     = "MIT"

  spec.required_ruby_version = ">= 3.3"

  spec.metadata["homepage_uri"]    = spec.homepage
  spec.metadata["source_code_uri"] = spec.homepage

  spec.files = Dir.chdir(File.expand_path(__dir__)) do
    Dir["{app,db}/**/*", "LICENSE", "lib/radiant_membership_manager.rb", "lib/radiant_membership_manager/**/*", "lib/tasks/*.rake",
        "config/importmap.rb", "config/locales/radiant_membership_manager/*.yml", "README.md"]
  end

  spec.add_dependency "activesupport", ">= 8.0", "< 9"
  spec.add_dependency "bigdecimal"
  spec.add_dependency "csv"
  spec.add_dependency "xero-ruby", "~> 20.0"
  # The branch admin pages' Excel downloads, as before.
  spec.add_dependency "spreadsheet", "~> 1.3"
  # The engine, inside Radiant: readers and groups come from the reader gem.
  spec.add_dependency "radiant_reader", ">= 4.0.0.alpha"
end
