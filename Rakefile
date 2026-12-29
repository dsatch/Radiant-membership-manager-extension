require "rake/testtask"

Rake::TestTask.new(:test) do |t|
  t.libs << "test" << "lib"
  t.pattern = "test/radiant_membership_manager/**/*_test.rb"
  t.warning = false
end

# The extension's Rails layer, inside Radiant. A separate run, since it
# boots Rails and the tests above don't.
Rake::TestTask.new("test:rails") do |t|
  t.libs << "test" << "lib"
  t.test_files = FileList["test/rails/**/*_test.rb"] - ["test/rails/migration_test.rb"]
  t.warning = false
end

# Apart from the others, since MySQL can't roll back a change to a table.
Rake::TestTask.new("test:migration") do |t|
  t.libs << "test" << "lib"
  t.pattern = "test/rails/migration_test.rb"
  t.warning = false
end

task default: [:test, "test:rails", "test:migration"]
