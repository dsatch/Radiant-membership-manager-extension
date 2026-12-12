require "rake/testtask"

Rake::TestTask.new(:test) do |t|
  t.libs << "test" << "lib"
  t.pattern = "test/radiant_membership_manager/**/*_test.rb"
  t.warning = false
end

task default: :test
