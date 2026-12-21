module RadiantMembershipManager
  # The membership admin pages, at the old addresses, drawn among Radiant's
  # own routes (see the engine), as the reader's are, so they use Radiant's
  # admin layout and route helpers.
  module AdminRoutes
    def self.draw(map)
      map.scope "admin", module: "radiant_membership_manager/admin", as: "admin" do
        map.resources :products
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
        map.resources :readers, only: [] do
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
