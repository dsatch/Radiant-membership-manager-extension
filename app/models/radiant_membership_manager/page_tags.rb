module RadiantMembershipManager
  # The membership manager's Radius tags, for pages and emails: from the
  # old extension's MessageSubscriptionTags, GroupRoleTags and BranchTags,
  # and the marketplace's greeting tags (AccountTags). Every tag and
  # attribute is kept. Included in ::Page by the engine.
  #
  # The officer and group list tags are named by settings (Dean, 23
  # December 2026), so each organisation has its own:
  #
  # - membership.group_roles: "president = 216" gives <r:president> and
  #   <r:president:reader>;
  # - membership.group_lists: "branches = 202" gives <r:branches>,
  #   <r:branches:each>, <r:branches:each:group>, <r:branch> and
  #   <r:branch:group>.
  #
  # A name another tag already has keeps that tag's meaning.
  #
  # Changes from the old tags:
  # - a page with a greeting isn't cached;
  # - an officer or group that has since been deleted shows nothing; the
  #   old tags failed;
  # - an officer tag outside a group says so; it failed too;
  # - r:group:admin_link is for a group members can choose (below the
  #   members group, with none below it) that has a home page, since only
  #   those have group admin pages. It was for groups directly below
  #   NZFFA's branches and action groups.
  module PageTags
    include ::Radiant::Taggable

    class TagError < StandardError; end

    desc %{
      Greets a signed-in member, with links to their dashboard, contact details, email address and password, the directory if it's on, and logout. Otherwise shows links to log in or sign up.

      *Usage:*
      <pre><code><r:hello_or_login /></code></pre>
    }
    tag("hello_or_login") { |_tag| membership_greeting(:hello_or_login) }

    desc %{
      Greets a signed-in member, as r:hello_or_login does. Otherwise shows nothing.

      *Usage:*
      <pre><code><r:hello_or_blank /></code></pre>
    }
    tag("hello_or_blank") { |_tag| membership_greeting(:hello_or_blank) }

    desc %{
      Shows the registration form in the page. The page needs jQuery.

      *Usage:*
      <pre><code><r:register /></code></pre>
    }
    tag("register") { |_tag| AccountTags.register }

    { "print_receipt" => [:print_subscriptions_url, "your subscription receipt"],
      "print_renewal" => [:print_renewal_subscriptions_url, "print your renewal form"],
      "renewal" => [:renew_subscriptions_url, "renew your subscription"] }.each do |name, (route, link_text)|
      desc %{
        Only for use in emails. The address of the recipient's own page to #{name.tr('_', ' ')}, which signs them in.

        *Usage:*
        <pre><code><r:recipient:subscription_#{name}_url /></code></pre>
      }
      tag("recipient:subscription_#{name}_url") { |tag| ERB::Util.html_escape(MemberLinks.url(route, tag.locals.recipient)) }

      desc %{
        Only for use in emails. A link to the recipient's own page to #{name.tr('_', ' ')}, which signs them in. The link says "#{link_text}" unless you give it other words.

        *Usage:*
        <pre><code><r:recipient:subscription_#{name}_link>#{link_text}</r:recipient:subscription_#{name}_link></code></pre>
      }
      tag("recipient:subscription_#{name}_link") do |tag|
        membership_link(tag, tag.render("recipient:subscription_#{name}_url"), link_text)
      end
    end

    desc %{
      Only for use in emails. The address of the recipient's latest unpaid subscription invoice, which signs them in. Renders nothing if they have none.

      *Usage:*
      <pre><code><r:recipient:subscription_invoice_url /></code></pre>
    }
    tag("recipient:subscription_invoice_url") do |tag|
      reader = tag.locals.recipient
      unpaid = Joining.new(reader).unpaid
      ERB::Util.html_escape(MemberLinks.url(:print_subscriptions_url, reader, id: unpaid.id)) if unpaid
    end

    desc %{
      Only for use in emails. A link to the recipient's latest unpaid subscription invoice, which signs them in. The link says "your invoice" unless you give it other words. Renders nothing if they have none.

      *Usage:*
      <pre><code><r:recipient:subscription_invoice_link>your invoice</r:recipient:subscription_invoice_link></code></pre>
    }
    tag("recipient:subscription_invoice_link") do |tag|
      url = tag.render("recipient:subscription_invoice_url")
      membership_link(tag, url, "your invoice") if url.present?
    end

    desc %{
      A link to the current group's admin page, if it has one. Shows the address unless you give it other words.

      *Usage:*
      <pre><code><r:group:admin_link>link text</r:group:admin_link></code></pre>
    }
    tag "group:admin_link" do |tag|
      group = tag.locals.group
      next unless group && AdministeredGroups.has_pages?(group)

      url = "/group_admin/#{group.id}"
      membership_link(tag, url, url)
    end

    # Radiant asks a page for its tags when it starts drawing it, so a
    # changed setting counts from the next page.
    def tags
      others = super
      @membership_setting_tags = SettingTags.definitions.except(*others)
      others + @membership_setting_tags.keys
    end

    def render_tag(name, binding)
      block = @membership_setting_tags && @membership_setting_tags[name.to_s]
      block ? block.call(binding) : super
    end

    # A page that has greeted someone is theirs alone.
    module Caching
      def cache? = !@greets_member && super
    end

    private

    def membership_greeting(name)
      @greets_member = true
      reader = RadiantReader::TagEnvironment.new(self).current_reader
      directory = ::Radiant::Config["reader.profiles_path"].presence || "directory" unless [nil, "", "none"].include?(::Radiant::Config["reader.directory_visibility"])
      # Radiant's own users needn't have a name as readers.
      AccountTags.public_send(name, reader_name: reader && (reader.name.presence || reader.preferred_name.presence || reader.email),
                                    paths: AccountTags::Paths.for(account_prefix: ::Radiant::Config["reader.preferences_path"].presence || "account", directory:))
    end

    def membership_link(tag, url, text)
      attributes = tag.attr.map { |name, value| %( #{name.downcase}="#{ERB::Util.html_escape(value)}") }.join
      %(<a href="#{url}"#{attributes}>#{tag.double? ? tag.expand : text}</a>)
    end
  end
end
