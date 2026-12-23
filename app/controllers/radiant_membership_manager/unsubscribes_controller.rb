module RadiantMembershipManager
  # Where a newsletter's unsubscribe link goes: a page with one button,
  # since some email scanners open every link, and the button, which email
  # programs can also press for the reader (UnsubscribeLink). No sign-in.
  # It never says whose link it is, as emails get forwarded: not @reader,
  # whom the shared page parts would name.
  class UnsubscribesController < RadiantReader::ApplicationController
    helper RadiantMembershipManager::MembershipHelper, RadiantMembershipManager::ReaderLinksHelper

    skip_before_action :require_reader
    # Email programs post without having opened the page. The signed link
    # is what allows it.
    skip_forgery_protection only: :create
    before_action :expires_now
    before_action :find_reader

    def show = render(:show)

    # Answers with a page, not a redirect, as email programs need.
    def create
      UnsubscribeLink.unsubscribe(@subscriber)
      render :done
    end

    private

    def find_reader
      response.headers["X-Robots-Tag"] = "noindex"
      response.headers["Referrer-Policy"] = "no-referrer"
      @subscriber = UnsubscribeLink.reader(scalar_param(:token)) if UnsubscribeLink.newsletter_group_id
      render :invalid, status: :not_found unless @subscriber
    end
  end
end
