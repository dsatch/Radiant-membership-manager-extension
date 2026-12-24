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

    # What a browser would send for a form on the page as it stands, so a
    # test covers its blank rows and starting values too. changes: field
    # name => value.
    def submit_form(selector, changes = {})
      form = css_select(selector).first or flunk("no form #{selector}")
      fields = form.css("input[name], select[name], textarea[name]").filter_map do |field|
        next if %w[submit button file].include?(field["type"]) || (%w[checkbox radio].include?(field["type"]) && !field["checked"])

        value = case field.name
                when "select" then (field.at_css("option[selected]") || field.at_css("option"))&.[]("value")
                when "textarea" then field.text.delete_prefix("\n")
                else field["value"] || (field["type"] == "checkbox" ? "on" : "")
                end
        [field["name"], value]
      end
      fields.reject! { |name, _| changes.key?(name) }
      post form["action"], params: URI.encode_www_form(fields + changes.to_a)
    end
  end
end
