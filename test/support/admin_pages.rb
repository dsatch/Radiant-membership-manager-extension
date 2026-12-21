module RadiantMembershipManager
  # Signing in to Radiant's admin as an administrator (or another role),
  # for the admin page tests. Test credentials, made here.
  module AdminPages
    def admin_user(login = "admin", admin: true)
      ::User.create!(name: login.capitalize, login:, email: "#{login}@example.nz", password: "Rimu-2026",
                     password_confirmation: "Rimu-2026", admin:)
    end

    def admin_sign_in(login = "admin", admin: true)
      admin_user(login, admin:) unless ::User.exists?(login:)
      post "/admin/login", params: { username_or_email: login, password: "Rimu-2026" }
      assert_response :redirect, "signed in to the admin"
    end
  end
end
