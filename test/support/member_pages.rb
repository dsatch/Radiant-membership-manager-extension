require "haml"
require "haml/rails_template"
require_relative "../legacy/actionpack/error_messages"
require_relative "old_subscription"

module RadiantMembershipManager
  # What the member pages' tests share: a Radiant layout showing each part,
  # an organisation set up like Specialty Timbers or like NZFFA, a member,
  # and the copies of the old Haml views each page is compared with:
  # Specialty Timbers' (legacy/, from its production branch) and NZFFA's
  # (from its master branch at bf0b6f3, in test/legacy/nzffa_views).
  # Comparing a new page with the old one: each drawn from the same start,
  # as nested tags. The test defines with_old_views.
  module ComparedPages
    # The page as nested tags, attributes sorted, whitespace collapsed,
    # empty class and style attributes and form tokens left out, and the
    # spam trap's hiding, which the old form left to each site's styles.
    def canonical(html)
      walk = lambda do |node|
        case node
        when Nokogiri::XML::Comment then nil
        when ->(n) { n.element? && n.name == "script" } then nil # compared on their own
        when Nokogiri::XML::Text then node.text.squish.presence
        when Nokogiri::XML::Element
          attributes = node.attribute_nodes.map { [_1.name, _1.value] }
                           .reject { |name, value| %w[class style].include?(name) && value.blank? }
                           .reject { |name, _| node["class"] == "innocuous" && %w[style autocomplete].include?(name) }
                           .map { |name, value| node.name == "label" && name == "for" && value == "pdnlb" ? [name, "reader_email"] : [name, value] }
                           .map { |name, value| name == "value" && node["name"] == "authenticity_token" ? [name, "-"] : [name, value] }
                           .sort.map { " #{_1}=#{_2.inspect}" }.join
          "<#{node.name}#{attributes}>#{node.children.filter_map(&walk).join(' ')}</#{node.name}>"
        else node.children.filter_map(&walk).join(" ")
        end
      end
      walk.(Nokogiri::HTML.fragment(html))
    end

    def assert_same_page(new, old)
      return pass if old == new

      at = old.last.chars.zip(new.last.chars).index { _1 != _2 } || [old.last.size, new.last.size].min
      flunk "status #{old.first} and #{new.first}; first difference at #{at}:\n" \
            "old: ...#{old.last[[at - 200, 0].max, 400]}\nnew: ...#{new.last[[at - 200, 0].max, 400]}"
    end

    # Runs the requests from the same start with each set of views: the
    # new views' page first.
    def both_ways(&requests)
      [false, true].map do |old|
        body = nil
        ActiveRecord::Base.transaction(requires_new: true) do
          reset!
          instance_variables.map { instance_variable_get(_1) }.grep(ActiveRecord::Base).select(&:persisted?).each(&:reload)
          old ? with_old_views { instance_exec(&requests) } : instance_exec(&requests)
          body = [response.status, canonical(response.body)]
          raise ActiveRecord::Rollback
        end
        body
      end
    end
  end

  module MemberPages
    extend ActiveSupport::Concern
    include ComparedPages

    LAYOUT = <<~RADIUS.freeze
      <div id="page"><h1><r:title /></h1>
      <% %w[controls signals welcome person body sidebar].each do |part| %>
      <div id="<%= part %>"><r:content part="<%= part %>" /></div>
      <% end %>
      </div>
    RADIUS

    # The settings both organisations share in these tests.
    COMMON = { "reader.layout" => "Member", "email.name" => "Members", "email.address" => "office@example.nz",
               "email.prefix" => nil, "email.layout" => nil, "site.name" => "Trees", "site.host" => "trees.example.com",
               "membership.website" => "https://trees.example.com", "membership.sender_email" => "office@example.nz",
               "membership.help_path" => nil, "membership.subscription_form_path" => nil }.freeze

    STNZ = { "membership.name" => "Specialty Timbers NZ", "membership.short_name" => "STNZ",
             "membership.member_id_label" => "Membership ID", "membership.features.subscription_on_details?" => "false",
             "membership.features.levels?" => "true", "membership.features.main_group?" => "false",
             "membership.features.magazine?" => "false", "membership.features.donations?" => "false" }.freeze

    NZFFA = { "membership.name" => "New Zealand Farm Forestry Association", "membership.short_name" => "NZFFA",
              "membership.member_id_label" => "Nzffa Membership", "membership.features.subscription_on_details?" => "true",
              "membership.features.levels?" => "true", "membership.features.main_group?" => "true",
              "membership.main_group_label" => "main branch", "membership.features.magazine?" => "true",
              "membership.features.donations?" => "true" }.freeze

    # NZFFA's wording, as its site's locale gives it (its cutover list has
    # the same file).
    # Specialty Timbers' wording, as its site's locale gives it.
    STNZ_TEXTS = {
      subscription_form: { level: "What is the size of your business?", own_group_heading: "%{group} Marketplace" },
      orders: { update_listing: "Please update your %{group} Marketplace Listing" },
      subscription: { in_group: "Listing in %{group} Marketplace?", level: "Forest Area:" }
    }.freeze

    NZFFA_TEXTS = {
      subscription_form: { level: "How many hectares of planted trees do you have?",
                           group_heading: "Select the %{heading} that you want to be a member of",
                           own_group_heading: "%{group} Marketplace",
                           main_group: "Select the main Branch or Action Group you want to belong to",
                           main_group_note: "Your primary branch Councillor participates in Association decision making.",
                           magazine_heading: "%{magazine} Magazine",
                           magazine_about: "This Quarterly publication is the official Journal of the NZ Farm Forestry " \
                                           "Association. Get it delivered.",
                           magazine_subscribe: "Subscribe to %{magazine} Magazine",
                           magazine_copies_question: "Do you want more than 1 copy of each edition? If so, how many copies " \
                                                     "of each edition of %{magazine} would you like?" },
      subscription: { in_group: "Listing in %{group} Marketplace?", level: "Forest Area:", magazine: "Receive %{magazine} Magazine?" },
      orders: { update_listing: "Please update your %{group} Marketplace Listing" },
      registration: {
        intro: "Registration with NZFFA is free. Once registered you have many choices... sign up for free e-newsletters " \
               "or choose from a range of subscription options.",
        about_html: File.read(File.expand_path("../legacy/nzffa_views/register_about.html", __dir__))
      }
    }.freeze

    # A payment provider for the tests: start sends the member to a fake
    # payment page, remembering what it was asked; result answers with
    # what the test said the provider would (answer), for the session id
    # the member comes back with.
    class FakeProvider
      attr_reader :started
      attr_accessor :answer

      def start(**args)
        (@started ||= []) << args
        OnlinePayments::Start.new(url: "https://pay.example/session/s#{@started.size}", id: "s#{@started.size}")
      end

      def result(params)
        raise ArgumentError, "no session" unless params["sessionId"]

        answer
      end
    end

    included do
      setup do
        OnlinePayments.gateway = @provider = FakeProvider.new
        @show_exceptions = Rails.application.env_config["action_dispatch.show_exceptions"]
        Rails.application.env_config["action_dispatch.show_exceptions"] = :none # errors raise in the tests
        Layout.create!(name: "Member", content: ERB.new(LAYOUT).result)
        @secretaries = RadiantReader::Group.create!(name: "Secretaries")
        @newsletter = RadiantReader::Group.create!(name: "Newsletter")
        @non_members = RadiantReader::Group.create!(name: "Small Scale Forest Grower Newsletter")
        settings(COMMON.merge("membership.secretary_group_id" => @secretaries.id.to_s,
                              "membership.newsletter_group_id" => @newsletter.id.to_s,
                              "membership.non_members_group_id" => @non_members.id.to_s))
        like_stnz
        %w[activation password_reset welcome].each do |function|
          RadiantReader::Message.create!(subject: function.humanize, body: "<r:recipient:name />", function_id: function)
        end
        @ann = RadiantReader::Reader.create!(forename: "Ann", surname: "Smith", email: "ann@example.nz", password: "Pinewood7",
                                             password_confirmation: "Pinewood7", activated_at: 1.year.ago,
                                             post_line1: "1 Tree Road", post_city: "Rotorua", postcode: "3010", phone: "07 123 4567")
        ActionMailer::Base.deliveries.clear
      end

      teardown do
        OnlinePayments.gateway = nil
        Rails.application.env_config["action_dispatch.show_exceptions"] = @show_exceptions
        I18n.reload!
      end
    end

    def settings(values) = values.each { |key, value| Radiant::Config[key] = value }

    # Rails 2.3's wording for a form's errors (activerecord 2.3.18's
    # locale/en.yml), which the old views' error_messages_for reads.
    RAILS23_ERRORS = { errors: { template: { header: { one: "1 error prohibited this %{model} from being saved",
                                                       other: "%{count} errors prohibited this %{model} from being saved" },
                                             body: "There were problems with the following fields:" } } }.freeze

    def like_stnz
      @site = :stnz
      settings(STNZ)
      I18n.reload!
      I18n.backend.eager_load! # so the locale files don't later replace what's stored here
      I18n.backend.store_translations(:en, activerecord: RAILS23_ERRORS)
      I18n.backend.store_translations(:en, radiant_membership_manager: STNZ_TEXTS)
    end

    def like_nzffa
      like_stnz
      I18n.reload!
      I18n.backend.eager_load!
      I18n.backend.store_translations(:en, activerecord: RAILS23_ERRORS)
      @site = :nzffa
      settings(NZFFA)
      I18n.backend.store_translations(:en, radiant_membership_manager: NZFFA_TEXTS)
    end

    def group(name, parent = nil, **attrs) = RadiantReader::Group.create!(name:, parent_id: parent&.id, **attrs)

    FFT_ABOUT = "Farm Forestry Timbers is a society representing producers of specialty timbers. Joining means you can " \
                "list your products or services and create adverts."

    def level(key, name, price, kind: "level", **attrs)
      LevelRecord.create!(key:, name:, annual_price: price, current_account_code: "4-1400", kind:, **attrs)
    end

    # Specialty Timbers' prices: three business sizes, the admin levy, the
    # marketplace group, and a product.
    def stnz_pricing
      like_stnz
      @members = group("Members")
      @fft = group("Farm Forestry Timbers", @members, description: FFT_ABOUT)
      settings("membership.members_group_id" => @members.id.to_s, "membership.surcharge_percent" => "2.3",
               "membership.surcharge_account_code" => "6-1180")
      level("small", "small", 50, position: 1)
      level("medium", "medium", 100, position: 2)
      level("large", "large", 200, position: 3)
      level("admin", "Admin levy", 20, kind: "add_on", required: true)
      SubscriptionGroupRecord.create!(group_id: @fft.id, annual_levy: 30, current_account_code: "4-1600")
      @book = ProductRecord.create!(name: "Pruning guide", price: 15, xero_account: "4-1700")
    end

    # NZFFA's: forest sizes, the admin levy, branches and action groups
    # with a main branch, the magazine by tier, and the research fund.
    def nzffa_pricing
      like_nzffa
      @members = group("Members")
      branches = group("Branches", @members)
      actions = group("Special Interest Groups", @members)
      @northland = group("Northland", branches, position: 1)
      @waikato = group("Waikato", branches, position: 2)
      @eucalypts = group("Eucalypt Action Group", actions)
      @fft = group("Farm Forestry Timbers", @members, description: FFT_ABOUT)
      @tgm = { "new_zealand" => group("TGM NZ"), "australia" => group("TGM Australia"), "everywhere_else" => group("TGM elsewhere") }
      settings("membership.members_group_id" => @members.id.to_s, "membership.surcharge_percent" => "2.3",
               "membership.surcharge_account_code" => "6-1180", "membership.magazine.name" => "NZ Tree Grower",
               "membership.magazine.member_pricing" => "optional", "membership.donations.fund_name" => "Research Fund",
               "membership.donations.account_code" => "4-2030")
      level("0-10", "0 - 10ha", 61, position: 1)
      level("11-40", "11 - 40ha", 81, position: 2)
      level("41-plus", "40+ ha", 101, position: 3)
      level("admin", "Admin levy", 40, kind: "add_on", required: true)
      { @waikato => 25, @northland => 20, @eucalypts => 10, @fft => 30 }.each do |g, levy|
        SubscriptionGroupRecord.create!(group_id: g.id, annual_levy: levy, current_account_code: "4-1610")
      end
      { "new_zealand" => [58, false], "australia" => [68, true], "everywhere_else" => [78, true] }.each_with_index do |(key, (price, free)), i|
        MagazineTierRecord.create!(key:, name: { "new_zealand" => "New Zealand", "australia" => "Australia",
                                                 "everywhere_else" => "Everywhere else" }[key],
                                   price_per_copy: price, current_account_code: "4-1500", group_id: @tgm[key].id,
                                   position: i, tax_free: free)
      end
      @book = ProductRecord.create!(name: "Pruning guide", price: 15, xero_account: "4-1700")
    end

    # A paid subscription for Ann, priced as the pages would.
    def paid_subscription(begins_on:, expires_on:, paid_on:, **choices)
      sub = Subscription.new(reader: @ann, begins_on:, expires_on:)
      sub.choices = choices
      sub.save!
      form = MemberSubscriptions::Form.new(begins_on:, expires_on:, choices: sub.choices)
      order = Order.new(subscription: sub)
      order.lines_from(Pricing.new.quote(@ann, form).lines)
      order.update!(paid_on:, payment_method: paid_on && "Cheque")
      sub
    end

    def sign_in(email = "ann@example.nz", password = "Pinewood7")
      post "/account/reader_session", params: { reader_session: { email:, password: } }
      assert_response :redirect, "signed in"
    end

    # The old views, for each site, changed only where Rails 8 or the
    # engine needs it (blocks that make forms are output, names in full)
    # and where Dean decided (see each change).
    OLD_VIEWS = %w[membership/register.html.haml membership/details.html.haml membership/update.html.haml
                   membership/_reader_form.html.haml
                   subscriptions/index.html.haml subscriptions/_status.html.haml subscriptions/_subscription.html.haml
                   subscriptions/new.html.haml subscriptions/modify.html.haml subscriptions/_membership_form.html.haml
                   subscriptions/_subscription_term_choices.html.haml subscriptions/_expiry_date.html.haml
                   subscriptions/_amount_to_pay.html.haml subscriptions/_quote_js.html.haml
                   subscriptions/_load_js_libs.html.haml
                   subscriptions/print.html.haml subscriptions/_print.html.haml subscriptions/_print_css.html.haml
                   orders/success.html.haml orders/failure.html.haml].freeze

    def self.old_views(site)
      (@old_views ||= {})[site] ||= begin
        dir = Dir.mktmpdir("old_member_views")
        Minitest.after_run { FileUtils.remove_entry(dir) }
        OLD_VIEWS.each do |view|
          source = old_view_source(site, view)
                   .gsub("- form_for", "= form_for").gsub(/^(\s*)-form_for/, "\\1= form_for")
                   .gsub(/(?<![\w:])Group\./, "RadiantMembershipManager::MemberPages::OldViewGroups.").gsub("Product.all", "RadiantMembershipManager::ProductRecord.order(:id)")
                   .gsub("=f.error_messages", "= old_error_messages_for(:reader, :object => @reader)")
                   .gsub(%r{(render (?::partial => )?)'subscriptions/}, "\\1'radiant_membership_manager/subscriptions/")
          source = changes(site, view).reduce(source) do |text, (from, to)|
            changed = from.is_a?(Regexp) ? text.gsub(from, to) : text.sub(from) { to }
            raise "#{site} #{view}: #{from.inspect} not found" if changed == text

            changed
          end
          path = File.join(dir, "radiant_membership_manager", view)
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, source)
        end
        dir
      end
    end

    # NZFFA's view where it differs, otherwise the one both sites had.
    def self.old_view_source(site, view)
      nzffa = File.expand_path(File.join("../legacy/nzffa_views", view), __dir__)
      return File.read(nzffa) if site == :nzffa && File.exist?(nzffa)

      File.read(File.expand_path(File.join("../../legacy/app/views", view), __dir__))
    end

    WRAP = "- @subscription = RadiantMembershipManager::MemberPages::OldSubscription.new(@subscription) if @subscription\n"

    # The levels, drawn as Specialty Timbers' form drew them, for NZFFA too.
    LEVELS = <<~'HAML'.gsub(/^/, "  ")
      %h3 How many hectares of planted trees do you have?
      %div#level{style: "display: flex; flex-direction: row"}
        - RadiantMembershipManager::LevelRecord.where(kind: "level").order(:position).each do |level|
          %div
            =f.radio_button :level, level.key
            =f.label "level_#{level.key}", level.name
    HAML

    # A group's tick, as one list of groups (decided 21 December 2026:
    # the marketplace, branches and action groups are all subscription
    # groups).
    def self.group_tick(group, checked) = "= check_box_tag \"subscription[group_ids][]\", #{group}.id, #{checked}, " \
                                          ":id => \"subscription_group_ids_\#{#{group}.id}\", :class => \"sgt\", :data => {:name => #{group}.name}"

    FFT_TICK = ["= f.check_box :belongs_to_fft, {class: 'sgt', checked: f.object.belongs_to_fft}, Group.fft_group.id"
                  .sub("Group.", "RadiantMembershipManager::MemberPages::OldViewGroups."),
                group_tick("RadiantMembershipManager::MemberPages::OldViewGroups.fft_group", "f.object.belongs_to_fft")].freeze

    MAGAZINE_AND_CONTRIBUTION = [
      [/:receive_tree_grower_magazine/, ":receive_magazine"], ["#tree_grower_delivery_location", "#magazine_delivery"],
      [/:tree_grower_delivery_location/, ":magazine_tier"], [/:nz_tree_grower_copies/, ":magazine_copies"],
      [/:contribute_to_research_fund/, ":contribute"], ["#research_fund_contribution_amount", "#contribution_amount"],
      ["#research_fund_contribution\n", "#contribution\n"], [/research_fund_contribution_amount/, "contribution_amount"],
      [/:research_fund_contribution_is_donation/, ":contribution_is_donation"]
    ].freeze

    # The newsletter boxes (NewsletterChoices), as Dean decided on 17
    # December 2026, in the old form's Haml.
    BOXES = <<~'HAML'.gsub(/^/, "  ")
      - boxes = choices.boxes(@reader.new_record? ? :registration : :account, (@reader.group_ids unless @reader.new_record?))
      - if boxes.any?
        %h3 Email Newsletters
        - boxes.each do |box|
          %p
            = check_box_tag "newsletter_boxes[]", box.key, box.ticked, :id => "newsletter_box_#{box.key}"
            = label_tag "newsletter_box_#{box.key}", newsletter_box_label(box)

    HAML

    MEMBER_ID = "%b= \"\#{Radiant::Config['membership.member_id_label']}:\"\n        = @reader.membership_id\n        %br\n"

    # The decided changes, view by view, each checked to apply.
    def self.changes(site, view)
      case [site, view]
      in [_, "subscriptions/index.html.haml" | "subscriptions/new.html.haml" | "subscriptions/modify.html.haml"]
        common = [[/\A/, WRAP]]
        case view
        when "subscriptions/new.html.haml"
          # The Help link: the membership.help_path setting (Dean, 21 December 2026).
          common + [["- help_page = Page.find(4307)\n", ""],
                    [/%span\.help\{style: "float: right"\}\n  = link_to "Help", help_page\.path\n/,
                     "- if organisation.help_path\n  %span.help{style: \"float: right\"}\n    = link_to \"Help\", organisation.help_path\n"]]
        when "subscriptions/modify.html.haml"
          # No select2: nothing used it.
          [[/\A/, WRAP.sub("OldSubscription.new(@subscription)", "OldSubscription.new(@subscription, :running => true)")],
           ["=stylesheet_link_tag 'select2'\n", ""]]
        else common
        end
      in [_, "subscriptions/_status.html.haml"]
        # Rails 2.3 gave a partial the instance variable of its name; Rails 8
        # needs it passed. Cancelling is a form, so it works without
        # scripts in any layout.
        [["=render 'radiant_membership_manager/subscriptions/subscription'",
          "=render 'radiant_membership_manager/subscriptions/subscription', :subscription => @subscription"],
         ["=link_to 'Cancel Subscription', cancel_subscriptions_path, :method => :post",
          "=button_to 'Cancel Subscription', cancel_subscriptions_path"]]
      in [_, "subscriptions/_print.html.haml"]
        # The letterhead from the organisation's settings, and the member
        # number by its label (Dean, 21 December 2026). The account and
        # payment sections changed more, and are tested on their own.
        [["=image_tag 'admin/nzffa_print_logo.png', :class => 'nzffa-logo'", "=image_tag organisation.logo_url, :class => 'logo'"],
         [".nzffa-logo-box", ".logo-box"],
         ["%h2 New Zealand Farm Forestry Association (Inc)", "%h2= organisation.name"],
         [/      %td\.nzffa-address\n.*?(?=      %td\.nzffa-contact-details)/m,
          "      %td.org-address= safe_join(organisation.postal_address_lines, tag.br)\n"],
         [/      %td\.nzffa-contact-details\n.*?(?=\n\.section)/m,
          "      %td.org-contact-details= safe_join(invoice_letterhead[:contact], tag.br)\n"],
         ["Membership id:\n        \#{@reader.nzffa_membership_id}",
          "\#{organisation.member_id_label}:\n        \#{@reader.membership_id}"],
         ["-if !@reader.receive_nzffa_members_newsletter?",
          "-if !@reader.group_ids.include?(organisation.newsletter_group_id)"],
         ["=check_box_tag :subscribe_to_nzffa_newsletter", "=check_box_tag :subscribe_to_newsletter"],
         [/\n=render 'radiant_membership_manager\/subscriptions\/print_account'.*\z/m, "\n"]]
      in [_, "orders/success.html.haml"]
        # The marketplace step needs the listing's address from Settings
        # (membership.marketplace_listing_path), as the marketplace is its
        # own gem now (Dean, 21 December 2026).
        [[/\A/, WRAP], ["-if @subscription.belongs_to_fft", "-if @subscription.belongs_to_fft && organisation.marketplace_listing_path"],
         ["'/adverts/edit_company_listing'", "organisation.marketplace_listing_path"]]
      in [_, "subscriptions/_subscription.html.haml"]
        # The level's name, where it was the old column's value.
        [["=subscription.ha_of_planted_trees", "=subscription.level_name"]]
      in [:stnz, "subscriptions/_membership_form.html.haml"]
        [["%div#business_size", "%div#level"], [/:business_size, '(\w+)'/, ":level, '\\1'"], [/:business_size_(\w+), /, ":level_\\1, "],
         ["%p#join_marketplace", "%p{:id => \"groups_\#{RadiantMembershipManager::MemberPages::OldViewGroups.fft_group.id}\"}"], FFT_TICK]
      in [:nzffa, "subscriptions/_membership_form.html.haml"]
        [[/  %h3 How many hectares.*?(?=\n  %h3 Select the Branches)/m, LEVELS.chomp],
         ["%p#associated_branches{", "%p{:id => \"groups_\#{RadiantReader::Group.find_by!(name: 'Branches').id}\", "],
         ["%p#special_interest_groups{", "%p{:id => \"groups_\#{RadiantReader::Group.find_by!(name: 'Special Interest Groups').id}\", "],
         ["= f.check_box :branches, {multiple: true, checked: f.object.branch_ids.include?(b.id), class: \"sgt\"}, b.id, nil",
          group_tick("b", "f.object.branch_ids.include?(b.id)")],
         ["= f.check_box :action_groups, {multiple: true, checked: f.object.action_group_ids.include?(b.id), class: \"sgt\"}, b.id, nil",
          group_tick("b", "f.object.action_group_ids.include?(b.id)")],
         ["%p#join_marketplace", "%p{:id => \"groups_\#{RadiantMembershipManager::MemberPages::OldViewGroups.fft_group.id}\"}"], FFT_TICK,
         ["#main_branch_selection", "#main_group_selection"],
         # The menu lists the groups chosen in the form's order, with the
         # member's main group chosen. The old one listed the marketplace,
         # action groups, then branches with none chosen; its script then
         # rebuilt it in the form's order keeping the first, so a renewal
         # came with the marketplace as main group, not the member's own.
         [/    - select_opt_ids = .*\n    - select_opt_ids \+= .*\n    - options = .*\n/,
          "    - options = options_for_select(chosen_in_form_order(f.object.chosen_group_ids).map { |id| [group_name(id), id] }, f.object.main_group_id)\n"],
         ["f.select :main_branch_id", "f.select :main_group_id"], *MAGAZINE_AND_CONTRIBUTION]
      in [:stnz, "membership/_reader_form.html.haml"]
        [["  %p\n    -if @reader.new_record?\n      =f.submit 'Signup'", "#{BOXES}  %p\n    -if @reader.new_record?\n      =f.submit 'Signup'"],
         # An address is needed only where there's a magazine (Dean, 24 December 2026).
         ["'Address', :class => :required", "'Address'"], ["'Town or City', :class => :required", "'Town or City'"],
         ['"Postcode", :class => :required', '"Postcode"']]
      in [:nzffa, "membership/_reader_form.html.haml"]
        [[/  %h3 Email Newsletters\n.*?(?=  %p\n    -if @reader.new_record\?)/m, BOXES]]
      in [:nzffa, "membership/details.html.haml"]
        [[/\A/, WRAP], ["-cols = %w[nzffa_membership_id email", "#{MEMBER_ID}        -cols = %w[email"]]
      in [:stnz, "membership/details.html.haml"]
        [["%b Membership ID:\n        = @reader.nzffa_membership_id\n        %br\n", MEMBER_ID],
         ["- if false", "- if Radiant::Config['membership.features.subscription_on_details?'] == 'true'"]]
      in [:nzffa, "membership/register.html.haml"]
        [["Asset.find_by_id(Radiant::Config['nzffa.subscription_form_asset_id']).try(:asset).try(:url)",
          "Radiant::Config['membership.subscription_form_path'].presence"]]
      else []
      end
    end

    # The old views' helpers.
    module OldViewHelpers
      def old_error_messages_for(*args) = OldErrorMessages.instance_method(:error_messages_for).bind_call(self, *args)
    end

    def self.old_controllers = [RadiantMembershipManager::MembershipController, RadiantMembershipManager::SubscriptionsController,
                                RadiantMembershipManager::OrdersController]

    def with_old_views
      controllers = MemberPages.old_controllers
      controllers.each { _1.helper(OldViewHelpers) }
      saved = controllers.to_h { [_1, _1._view_paths] }
      Haml::RailsTemplate.set_options(escape_html: false)
      controllers.each { _1.prepend_view_path(MemberPages.old_views(@site)) }
      yield
    ensure
      saved&.each { |controller, paths| controller._view_paths = paths }
    end
  end
end
