module RadiantMembershipManager
  # The membership admin pages, at the old addresses, drawn among Radiant's
  # own routes (see the engine), as the reader's are, so they use Radiant's
  # admin layout and route helpers.
  module AdminRoutes
    def self.draw(map)
      map.scope "admin", module: "radiant_membership_manager/admin", as: "admin" do
        map.resources :products
        map.post "readers/groups/:id/friends", to: "group_friends#create", as: :friends_group
        # No new-order page (Dean, 21 December 2026): orders come from
        # subscriptions.
        map.resources :orders, only: %i[index show edit update destroy]
        map.resources :reports, only: :index do
          map.collection do
            RadiantMembershipManager::AdminReports::KEYS.each { |key| map.get key }
          end
        end
        map.resources :subscriptions, except: :destroy do
          map.get :renew, on: :member
          map.get :print, on: :member
          map.get :print_renewal, on: :member
          map.post :quote_upgrade, on: :member
          map.get :batches_to_print, on: :collection
          map.get :print_batch, on: :collection
          map.post :reapply_subscription_groups, on: :collection
        end
        # Renewing members where the organisation takes no payments on its
        # website (Dean, 26 December 2026).
        map.get "subscriptions/renewals/:year", to: "renewals#show", as: :renewals, constraints: { year: /\d{4}/ }
        map.post "subscriptions/renewals/:year/email", to: "renewals#email", as: :email_renewals, constraints: { year: /\d{4}/ }
        map.post "subscriptions/renewals/:year/renew", to: "renewals#renew", as: :renew_everyone, constraints: { year: /\d{4}/ }
        # Applications to join (Readers → Applications).
        map.resources :membership_applications, only: %i[index show], path: "readers/applications" do
          map.post :approve, on: :member
          map.post :decline, on: :member
        end
        # The Xero page (Readers → Xero, Dean 21 December 2026), and the
        # sign-in callback at XeroApi::CALLBACK_PATH; a sync's page is
        # /admin/readers/xero/:id.
        map.resources :xero, only: %i[index show], path: "readers/xero" do
          map.collection do
            map.get :connect
            map.get :callback
            map.post :send_orders
            map.post :sync_payments
          end
        end
        # The setup wizard (Readers → Setup; Dean, 24 December 2026): the
        # checklist, and a page for each step at /admin/readers/setup/:step.
        # The guided setup, a question to a page, comes before the steps,
        # which would take its addresses for theirs.
        map.scope "readers/setup/guide", controller: "setup_guide", as: "setup_guide" do
          map.get "/", action: :start
          map.get "find-pages", action: :pages, as: :pages
          map.post :create, as: :create
          map.post :forget
          map.get ":id", action: :show, as: :question
          map.put ":id", action: :update
        end
        map.resources :setup, only: %i[index show update], path: "readers/setup" do
          map.collection do
            map.post :open
            map.post :test_email
          end
        end
        map.resources :readers, only: [] do
          map.post :xero_contact, to: "xero#reader_contact"
          map.resources :subscriptions, only: %i[new create] do
            map.post :quote_new, on: :collection
            # Was a link; a form button now, as on the member's page.
            map.post :cancel, on: :member
          end
        end
      end
    end
  end
end
