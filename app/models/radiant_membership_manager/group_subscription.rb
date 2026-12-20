module RadiantMembershipManager
  # A subscription's subscription group.
  class GroupSubscription < ActiveRecord::Base
    belongs_to :group, class_name: "RadiantReader::Group"
    belongs_to :subscription
  end
end
