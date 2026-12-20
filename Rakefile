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
  t.pattern = "test/rails/**/*_test.rb"
  t.warning = false
end

task default: [:test, "test:rails"]
