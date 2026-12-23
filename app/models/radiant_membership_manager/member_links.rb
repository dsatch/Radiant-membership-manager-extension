module RadiantMembershipManager
  # The links in emails that take a member to their own renewal, receipt
  # or renewal form, signing them in with their token, as before. They're
  # at the organisation's website from Settings.
  module MemberLinks
    module_function

    def url(route, reader)
      website = URI(::Radiant::Config["membership.website"].to_s.strip)
      Engine.routes.url_helpers.public_send(route, reader_id: reader.id, token: token(reader), protocol: website.scheme || "http",
                                                   host: website.host, port: (website.port unless website.port == website.default_port))
    end

    # A reader brought in without a token is given one.
    def token(reader)
      reader.update_columns(perishable_token: RadiantReader::Passwords.friendly_token) if reader.perishable_token.blank?
      reader.perishable_token
    end
  end
end
