# The guided setup's answers so far (SetupGuide; Dean, 26 December 2026):
# one row while it's being filled in, and none once everything's been made.
class CreateMembershipSetupAnswers < ActiveRecord::Migration[8.0]
  def change
    create_table :membership_setup_answers, if_not_exists: true do |t|
      t.text :answers                       # JSON
      t.timestamps
    end
  end
end
