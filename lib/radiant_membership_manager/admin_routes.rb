module RadiantMembershipManager
  # The membership admin pages, at the old addresses, drawn among Radiant's
  # own routes (see the engine), as the reader's are, so they use Radiant's
  # admin layout and route helpers.
  module AdminRoutes
    def self.draw(map)
      map.scope "admin", module: "radiant_membership_manager/admin", as: "admin" do
        map.resources :products
      end
    end
  end
end
