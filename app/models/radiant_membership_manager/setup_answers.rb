module RadiantMembershipManager
  # The guided setup's answers, kept until everything is made (SetupGuide).
  # There's one set, which administrators share.
  class SetupAnswers < ActiveRecord::Base
    self.table_name = "membership_setup_answers"
    serialize :answers, type: Hash, coder: JSON

    def self.current = order(:id).first || new
  end
end
