# The membership pages, at the old addresses. The engine is mounted at the
# site's root ahead of Radiant's page routes (see the engine), so anything
# not matched here goes on to Radiant. Every named route answers any
# method, as Rails 2's did.
RadiantMembershipManager::Engine.routes.draw do
  match "membership/details", to: "membership#details", as: :membership_details, via: :all
  match "membership/register", to: "membership#register", as: :register_membership, via: :all
  match "membership/update", to: "membership#update", as: :update_membership, via: :all
  # The member's subscription pages, at the old addresses and methods.
  resources :subscriptions, only: %i[index new create] do
    collection do
      post :quote_new
      post :quote_upgrade
      get :modify
      put :upgrade
      get :renew
      get :print_renewal
      get :print
      post :cancel
    end
  end

  # Paying an order online.
  resources :orders, only: [] do
    member do
      get :make_payment
      get :show_payment_info
    end
    collection do
      get :payment_finished
      # The provider's background notice, in case the member never comes
      # back; providers send it by GET or POST.
      match :payment_notification, via: %i[get post]
    end
  end

  # Was named new_reader, which is the reader gem's own route's name.
  match "become-a-member", to: "membership#register", as: :become_a_member, via: :all
end
