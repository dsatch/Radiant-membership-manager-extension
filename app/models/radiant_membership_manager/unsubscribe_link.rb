module RadiantMembershipManager
  # The unsubscribe link in newsletters (Dean, 24 December 2026): branch
  # admins' messages, and administrators' sent to "Selected groups who are
  # subscribed to newsletter", since those go by the newsletter group and
  # no others do. It takes the reader out of that group.
  #
  # The link holds the reader's id, signed, so it can't be made up or
  # changed. It doesn't sign them in or expire, and does nothing else.
  module UnsubscribeLink
    PURPOSE = :newsletter_unsubscribe

    module_function

    def newsletter_group_id = RadiantMembershipManager.organisation.newsletter_group_id

    def subscribed?(reader)
      id = newsletter_group_id
      !id.nil? && reader.persisted? && RadiantReader::Membership.exists?(reader_id: reader.id, group_id: id)
    end

    def url(reader) = MemberLinks.at_website(Engine, :unsubscribe_url, token: reader.signed_id(purpose: PURPOSE))
    def reader(token) = RadiantReader::Reader.find_signed(token, purpose: PURPOSE)

    def unsubscribe(reader)
      RadiantReader::Membership.where(reader_id: reader.id, group_id: newsletter_group_id).destroy_all
    end

    # An email's headers and body with the link: at the foot of the email,
    # and for the unsubscribe button email programs show themselves
    # (RFC 8058, which needs https). Someone who isn't subscribed, such as
    # a branch admin who gets every message, has nothing to stop.
    def add_to(headers, reader)
      return headers unless subscribed?(reader)

      address = url(reader)
      headers = headers.merge(body: with_footer(headers[:body].to_s, address))
      return headers unless address.start_with?("https://")

      headers.merge("List-Unsubscribe" => "<#{address}>", "List-Unsubscribe-Post" => "List-Unsubscribe=One-Click")
    end

    def with_footer(html, address)
      words = ->(key) { ERB::Util.html_escape(I18n.t("radiant_membership_manager.unsubscribe.#{key}", **RadiantMembershipManager.organisation.interpolations)) }
      footer = "<p style=\"font-size: 85%\">#{words["footer"]} <a href=\"#{ERB::Util.html_escape(address)}\">#{words["link"]}</a></p>\n"
      at = html.rindex(%r{</body>}i) || html.length
      html.dup.insert(at, footer)
    end
  end
end
