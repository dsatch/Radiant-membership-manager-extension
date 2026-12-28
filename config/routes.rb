# The membership pages, at the old addresses. The engine is mounted at the
# site's root ahead of Radiant's page routes (see the engine), so anything
# not matched here goes on to Radiant. Every named route answers any
# method, as Rails 2's did.
RadiantMembershipManager::Engine.routes.draw do
  # Registering, the member's details and updating them are the reader's
  # pages now (Dean, 26 December 2026); pages, emails and bookmarks still
  # have the old addresses. Not permanent, as browsers keep those for good.
  { "membership/details" => :reader_dashboard_path, "membership/update" => :reader_edit_profile_path,
    "membership/register" => :registration_path, "become-a-member" => :registration_path }.each do |old, page|
    match old, via: :all, to: redirect(status: 302) { |_path, _request| RadiantReader::Engine.routes.url_helpers.public_send(page) }
  end
  # Becoming a member, and renewing where the organisation takes no
  # payments on its website (Dean, 26 December 2026).
  get "membership/join", to: "joining#new", as: :join
  post "membership/join", to: "joining#create"
  get "membership/renew", to: "joining#renew", as: :renew_membership
  post "membership/renew", to: "joining#renewed"
  # The subscriptions someone pays for, for other people.
  get "membership/paying", to: "paying#index", as: :paying
  get "membership/paying/invoices/:id", to: "paying#invoice", as: :paying_invoice
  post "membership/paying/renew", to: "paying#renew", as: :paying_renew
  # The unsubscribe link in newsletters.
  get "membership/unsubscribe/:token", to: "unsubscribes#show", as: :unsubscribe
  post "membership/unsubscribe/:token", to: "unsubscribes#create"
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

  # The group admin pages, at the old addresses, for a group's secretary.
  scope "group_admin/:group_id", constraints: { group_id: /\d+/ } do
    get "/", to: "group_admin#index", as: :group_admin
    get "past_members", to: "group_admin#past_members", as: :group_admin_past_members
    get "last_year_members", to: "group_admin#last_year_members", as: :group_admin_last_year_members
    get "email", to: "group_admin#email", as: :group_admin_email
    get "email_past_members", to: "group_admin#email_past_members", as: :group_admin_email_past_members
    get "email_last_year_members", to: "group_admin#email_last_year_members", as: :group_admin_email_last_year_members
    # The group's friends, when it has a friends group.
    get "friends", to: "group_admin#friends", as: :group_admin_friends
    get "email_friends", to: "group_admin#email_friends", as: :group_admin_email_friends
    resources :friends, only: %i[new create destroy], controller: "group_admin_friends", as: :group_admin_friendships, param: :reader_id
    get "edit/:reader_id", to: "group_admin#edit", as: :group_admin_edit
    match "update/:reader_id", to: "group_admin#update", as: :group_admin_update, via: %i[post put patch]
    resources :messages, controller: "group_admin_messages", as: :group_admin_messages do
      member do
        get :preview
        post :deliver
      end
    end
  end

  # The group admin pages were at branch_admin, which old links and
  # bookmarks still use.
  get "branch_admin/:group_id(/*page)", constraints: { group_id: /\d+/ }, format: false, to: redirect { |path, request|
    ["/group_admin/#{path[:group_id]}", *path[:page]].join("/") + (request.query_string.present? ? "?#{request.query_string}" : "")
  }
end
