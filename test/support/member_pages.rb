require "haml"
require "haml/rails_template"
require_relative "../legacy/actionpack/error_messages"

module RadiantMembershipManager
  # What the member pages' tests share: a Radiant layout showing each part,
  # an organisation set up like Specialty Timbers or like NZFFA, a member,
  # and the copies of the old Haml views each page is compared with:
  # Specialty Timbers' (legacy/, from its production branch) and NZFFA's
  # (from its master branch at bf0b6f3, in test/legacy/nzffa_views).
  module MemberPages
    extend ActiveSupport::Concern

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
    NZFFA_TEXTS = {
      registration: {
        intro: "Registration with NZFFA is free. Once registered you have many choices... sign up for free e-newsletters " \
               "or choose from a range of subscription options.",
        about_html: File.read(File.expand_path("../legacy/nzffa_views/register_about.html", __dir__))
      }
    }.freeze

    included do
      setup do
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
    end

    def like_nzffa
      like_stnz
      @site = :nzffa
      settings(NZFFA)
      I18n.backend.store_translations(:en, radiant_membership_manager: NZFFA_TEXTS)
    end

    def sign_in(email = "ann@example.nz", password = "Pinewood7")
      post "/account/reader_session", params: { reader_session: { email:, password: } }
      assert_response :redirect, "signed in"
    end

    # The old views, for each site, changed only where Rails 8 or the
    # engine needs it (blocks that make forms are output, names in full)
    # and where Dean decided (see each change).
    OLD_VIEWS = %w[membership/register.html.haml membership/details.html.haml membership/update.html.haml
                   membership/_reader_form.html.haml].freeze

    def self.old_views(site)
      (@old_views ||= {})[site] ||= begin
        dir = Dir.mktmpdir("old_member_views")
        Minitest.after_run { FileUtils.remove_entry(dir) }
        OLD_VIEWS.each do |view|
          source = old_view_source(site, view)
                   .gsub("- form_for", "= form_for")
                   .gsub("=f.error_messages", "= old_error_messages_for(:reader, :object => @reader)")
                   .gsub(%r{render '(subscriptions)/}, "render 'radiant_membership_manager/\\1/")
          source = changes(site, view).reduce(source) do |text, (from, to)|
            changed = text.sub(from) { to }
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

    def self.old_view_source(site, view)
      root = site == :stnz ? "../../legacy/app/views" : "../legacy/nzffa_views"
      File.read(File.expand_path(File.join(root, view), __dir__))
    end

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
      in [:stnz, "membership/_reader_form.html.haml"]
        [["  %p\n    -if @reader.new_record?\n      =f.submit 'Signup'", "#{BOXES}  %p\n    -if @reader.new_record?\n      =f.submit 'Signup'"]]
      in [:nzffa, "membership/_reader_form.html.haml"]
        [[/  %h3 Email Newsletters\n.*?(?=  %p\n    -if @reader.new_record\?)/m, BOXES]]
      in [:stnz, "membership/details.html.haml"]
        [["%b Membership ID:\n        = @reader.nzffa_membership_id\n        %br\n", MEMBER_ID],
         ["- if false", "- if Radiant::Config['membership.features.subscription_on_details?'] == 'true'"]]
      in [:nzffa, "membership/details.html.haml"]
        [["-cols = %w[nzffa_membership_id email", "#{MEMBER_ID}        -cols = %w[email"]]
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

    def self.old_controllers = [RadiantMembershipManager::MembershipController]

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

    # The page as nested tags, attributes sorted, whitespace collapsed,
    # empty class and style attributes and form tokens left out.
    def canonical(html)
      walk = lambda do |node|
        case node
        when Nokogiri::XML::Comment then nil
        when Nokogiri::XML::Text then node.text.squish.presence
        when Nokogiri::XML::Element
          attributes = node.attribute_nodes.map { [_1.name, _1.value] }
                           .reject { |name, value| %w[class style].include?(name) && value.blank? }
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
end
