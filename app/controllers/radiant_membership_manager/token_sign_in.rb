module RadiantMembershipManager
  # Signing a reader in from the link in their email (MemberLinks), for the
  # pages those links go to. A link that's no longer good asks them to sign
  # in, and then shows the page.
  module TokenSignIn
    private

    def sign_in_from_token
      return unless params[:reader_id] && params[:token]
      return if current_reader && current_reader.id.to_s == params[:reader_id].to_s

      reader = RadiantReader::Reader.find_by(id: params[:reader_id].to_s, perishable_token: params[:token].to_s)
      if reader
        self.current_reader = reader
      else
        flash[:error] = "Could not log in with that token. Please try logging in manually."
      end
    ensure
      require_reader
    end
  end
end
