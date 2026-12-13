require "erb"

module RadiantMembershipManager
  # What the <r:hello_or_login/>, <r:hello_or_blank/> and <r:register/>
  # tags show. They moved here from the marketplace, whose old code
  # defined them, because they link to the membership manager's pages;
  # the names are unchanged, so pages using them keep working. The engine
  # registers them as Radius tags once Radiant's extension API is settled.
  #
  # Two changes from the marketplace's version: the reader's name is
  # escaped, so a name containing HTML shows as typed instead of becoming
  # part of the page, and the account links follow reader's
  # reader.preferences_path setting instead of always using /account.
  # The link text is in the locale file.
  module AccountTags
    Paths = Data.define(:dashboard, :login, :logout, :account_details, :register) do
      # account_prefix: reader's reader.preferences_path setting.
      def self.for(account_prefix: "account")
        prefix = "/#{account_prefix.to_s.delete_prefix('/').delete_suffix('/')}"
        new(dashboard: "#{prefix}/", login: "#{prefix}/login", logout: "#{prefix}/logout",
            account_details: "/membership/details/", register: "/membership/register/")
      end
    end

    # <r:hello_or_login/>: a greeting and account links for a signed-in
    # reader; otherwise links to log in or sign up.
    def self.hello_or_login(reader_name:, paths: Paths.for)
      return hello(reader_name, paths) if reader_name
      t(:login_or_signup, login: link(paths.login, t(:login)), signup: link(paths.register, t(:signup)))
    end

    # <r:hello_or_blank/>: the same greeting, or nothing.
    def self.hello_or_blank(reader_name:, paths: Paths.for)
      reader_name ? hello(reader_name, paths) : ""
    end

    # <r:register/>: loads the registration form into the page with
    # jQuery. The box keeps the id "adverts" from the marketplace's tags,
    # as sites' styles may use it.
    def self.register(paths: Paths.for)
      %(<div id="adverts"></div> <script type="text/javascript">$('#adverts').load('#{paths.register.delete_suffix('/')}')</script>)
    end

    def self.hello(name, paths)
      links = [link(paths.dashboard, t(:dashboard)), link(paths.account_details, t(:your_account)), link(paths.logout, t(:logout))]
      "#{t(:hello, name: ERB::Util.html_escape(name))} #{links.join(' | ')}"
    end

    def self.link(href, text) = "<a href='#{ERB::Util.html_escape(href)}'>#{text}</a>"
    def self.t(key, **values) = I18n.t("radiant_membership_manager.account_tags.#{key}", **values)
    private_class_method :hello, :link, :t
  end
end
