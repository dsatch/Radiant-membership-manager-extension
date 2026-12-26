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
      Renders the contained elements if whoever is looking at the page is signed in and a member: in the members group, which is chosen in the reader settings. It means the same on every page. If no members group is chosen, nobody is a member.

      With a @group@ attribute, a name or an id, it's whether they're in that group instead. An id still works after the group is renamed. For more than one group, put commas between them: it's whether they're in any of them.

      It works on public pages too, which are then made afresh for each visitor. Don't put it inside @r:cache@, which would show everyone the same. It changes what a page shows, but doesn't protect it: for anything confidential, use a page only members can open. In an email, it's about the recipient. A page included in a group's message shows what someone not signed in would see.

      *Usage:*
      <pre><code><r:if_member>Welcome back</r:if_member></code></pre>
      <pre><code><r:if_member group="Seniors">...</r:if_member></code></pre>
      <pre><code><r:if_member group="Seniors, Seniors coach">...</r:if_member></code></pre>
    }
    tag("if_member") { |tag| tag.expand if member_here?(tag) }

    desc %{
      Renders the contained elements unless whoever is looking at the page is signed in and a member. With a @group@ attribute, a name or an id, it's unless they're in that group, or in any of several with commas between them. See @r:if_member@.

      *Usage:*
      <pre><code><r:unless_member>How to join</r:unless_member></code></pre>
      <pre><code><r:unless_member group="Seniors">...</r:unless_member></code></pre>
    }
    tag("unless_member") { |tag| tag.expand unless member_here?(tag) }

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

    desc %{
      The current group's yearly levy, such as NZD 15.00, from its page under Readers → Groups. It shows 0.00 for a group that's free, and nothing for one with no levy, which members can't choose. It's the usual levy: a member's special cases, or joining part way through a year, can make theirs less.

      *Usage:*
      <pre><code><r:group id="12"><r:levy /></r:group></code></pre>
    }
    tag("group:levy") { |tag| levy_of(tag.locals.group)&.then { yearly_price(_1) } }

    desc %{
      Renders the contained elements if the current group has a levy to pay, so not for one that's free.

      *Usage:*
      <pre><code><r:group:if_levy>It costs <r:levy /> a year.</r:group:if_levy></code></pre>
    }
    tag("group:if_levy") { |tag| tag.expand if levy_of(tag.locals.group).to_d.positive? }

    desc %{
      Renders the contained elements if the current group is free, or has no levy.

      *Usage:*
      <pre><code><r:group:unless_levy>Free with your membership.</r:group:unless_levy></code></pre>
    }
    tag("group:unless_levy") { |tag| tag.expand unless levy_of(tag.locals.group).to_d.positive? }

    { "membership_levels" => ["level", "membership level on offer", "The membership levels, of which each member has one."],
      "membership_charges" => ["add_on", "charge added to every membership, such as an admin levy",
                               "What every member pays on top of their level, such as an admin levy. Optional add-ons aren't included."] }.each do |list, (kind, one, about)|
      desc %{
        #{about} Shows nothing by itself: use @r:#{list}:each@.

        *Usage:*
        <pre><code><r:#{list}><ul><r:each><li><r:name />: <r:price /></li></r:each></ul></r:#{list}></code></pre>
      }
      tag(list, &:expand)

      desc %{
        Goes through each #{one}, in their order in the settings.

        *Usage:*
        <pre><code><r:#{list}:each><r:name />: <r:price /></r:#{list}:each></code></pre>
      }
      tag("#{list}:each") do |tag|
        LevelRecord.ordered.where(kind:, active: true, **(kind == "add_on" ? { required: true } : {})).map { |level|
          tag.locals.membership_level = level
          tag.expand
        }.join
      end

      { "name" => "name", "description" => "description" }.each do |field, words|
        desc %{
          The #{words} of the current #{one}.

          *Usage:*
          <pre><code><r:#{list}:each><r:#{field} /></r:#{list}:each></code></pre>
        }
        tag("#{list}:each:#{field}") { |tag| ERB::Util.html_escape(tag.locals.membership_level.public_send(field)) }
      end

      desc %{
        The price for a full year of the current #{one}, such as NZD 50.00.

        *Usage:*
        <pre><code><r:#{list}:each><r:price /></r:#{list}:each></code></pre>
      }
      tag("#{list}:each:price") { |tag| yearly_price(tag.locals.membership_level.annual_price) }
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

    # A page that has greeted someone, or asked whether they're a member, is
    # theirs alone.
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

    # Only the group itself counts, as those below the members group include
    # its friends (Dean, 27 December 2026).
    def member_here?(tag)
      @greets_member = true
      ids = tag.attr["group"] ? groups_named(tag).map(&:id) : [::Radiant::Config["membership.members_group_id"].to_i]
      reader = respond_to?(:mailer_vars) ? mailer_vars&.[](:@reader) : RadiantReader::TagEnvironment.new(self).current_reader
      reader.present? && reader.group_ids.intersect?(ids)
    end

    # The groups a tag names, by name or id. A name can have a comma in it,
    # so all of it is tried as one first.
    def groups_named(tag)
      find = ->(name) { name.match?(/\A\d+\z/) ? RadiantReader::Group.find_by(id: name) : RadiantReader::Group.find_by(name:) }
      given = tag.attr["group"].to_s
      whole = find[given] and return [whole]

      names = given.split(",").map(&:strip).reject(&:empty?)
      names = [given] if names.empty?
      names.map { |name| find[name] || raise(TagError, "r:#{tag.name}: no group #{name}") }
    end

    def levy_of(group) = SubscriptionGroupRecord.find_by(group_id: group.id, active: true)&.annual_levy

    # The setting is read by itself, as the tags named by settings are.
    def yearly_price(amount)
      currency = ::Radiant::Config["membership.currency"].presence || "NZD"
      "#{ERB::Util.html_escape(currency)} #{ActiveSupport::NumberHelper.number_to_delimited(format('%.2f', amount))}"
    end

    def membership_link(tag, url, text)
      attributes = tag.attr.map { |name, value| %( #{name.downcase}="#{ERB::Util.html_escape(value)}") }.join
      %(<a href="#{url}"#{attributes}>#{tag.double? ? tag.expand : text}</a>)
    end
  end
end
