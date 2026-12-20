# The membership pages, at the old addresses. The engine is mounted at the
# site's root ahead of Radiant's page routes (see the engine), so anything
# not matched here goes on to Radiant. Every named route answers any
# method, as Rails 2's did.
RadiantMembershipManager::Engine.routes.draw do
  match "membership/details", to: "membership#details", as: :membership_details, via: :all
  match "membership/register", to: "membership#register", as: :register_membership, via: :all
  match "membership/update", to: "membership#update", as: :update_membership, via: :all
  # Was named new_reader, which is the reader gem's own route's name.
  match "become-a-member", to: "membership#register", as: :become_a_member, via: :all
end
