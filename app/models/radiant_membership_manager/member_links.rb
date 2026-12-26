module RadiantMembershipManager
  # The links in emails that take a member to their own renewal, receipt
  # or renewal form, signing them in with their token, as before. They're
  # at the organisation's website from Settings.
  module MemberLinks
    module_function

    def url(route, reader, **parts) = at_website(Engine, route, **parts, reader_id: reader.id, token: token(reader))

    # The reader extension's pages: choosing a new password with the token
    # in the link, and asking for another link.
    def password_url(reader) = at_website(RadiantReader::Engine, :repassword_me_url, id: reader.id, confirmation_code: token(reader))
    def password_reset_url = at_website(RadiantReader::Engine, :new_password_reset_url)

    # A page of the admin, by its address below /admin.
    def admin_url(path) = "#{::Radiant::Config['membership.website'].to_s.strip.chomp('/')}/admin/#{path}"

    def at_website(engine, route, **parts)
      website = URI(::Radiant::Config["membership.website"].to_s.strip)
      engine.routes.url_helpers.public_send(route, **parts, protocol: website.scheme || "http", host: website.host,
                                                            port: (website.port unless website.port == website.default_port))
    end

    # A reader brought in without a token is given one.
    def token(reader)
      reader.update_columns(perishable_token: RadiantReader::Passwords.friendly_token) if reader.perishable_token.blank?
      reader.perishable_token
    end
  end
end
