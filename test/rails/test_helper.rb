# Boots Radiant, from the radiant gem, with the reader and this extension
# loaded, on an empty database, for the tests of the extension's Rails
# layer. The database is a file in a temporary folder (an in-memory one
# would be a separate database for each connection), removed when the
# tests finish.
require "tmpdir"
require "fileutils"
ENV["RAILS_ENV"] = "test"
database_dir = Dir.mktmpdir("radiant_membership_manager_test")
at_exit { FileUtils.remove_entry(database_dir) }
# On MySQL instead, if TEST_DATABASE_URL names an empty database.
ENV["DATABASE_URL"] = ENV["TEST_DATABASE_URL"] || "sqlite3:#{database_dir}/test.sqlite3"

radiant = Gem.loaded_specs.fetch("radiant").full_gem_path
require File.join(radiant, "config/environment")

# Radiant's tables, then the reader's, then this extension's. Rails' own
# test schema upkeep is turned off, since it would reload Radiant's
# schema.rb over them.
ActiveRecord.maintain_test_schema = false
ActiveRecord::Schema.verbose = false
ActiveRecord::Migration.verbose = false
load File.join(radiant, "db/schema.rb")
# Loading the schema records as run every migration Rails can see up to the
# schema's version, the extensions' included once Radiant's schema is newer
# than them; take theirs back off, so they run.
schema_migrations = ActiveRecord::SchemaMigration.new(ActiveRecord::Base.connection_pool)
[RadiantReader::Engine, RadiantPageReaderGroupPermissions::Engine, RadiantMembershipManager::Engine].each do |engine|
  migrations = ActiveRecord::MigrationContext.new(engine.root.join("db/migrate").to_s)
  migrations.migrations.each { schema_migrations.delete_version(_1.version.to_s) }
  migrations.migrate
end

require "rails/test_help"

# Radiant keeps its settings in the cache, and a file in its own tmp folder
# to say when they change. Test runs at the same time would share both, and
# read each other's settings.
Rails.cache = ActiveSupport::Cache::MemoryStore.new
Radiant::Config.define_singleton_method(:cache_path) { database_dir }

# Radiant caches settings outside the database, so a test's rollback
# doesn't undo them: each test starts from the database's settings.
ActiveSupport::TestCase.setup { Radiant::Config.initialize_cache }

# The tests register people at once, and from one address.
RadiantReader::RegistrationLimits.enabled = false if defined?(RadiantReader::RegistrationLimits)
