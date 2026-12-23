require_relative "admin_pages"
require_relative "member_pages"

module RadiantMembershipManager
  # A group with a secretary, members and past members, for the group
  # admin pages' tests. Today is 15 June 2026.
  module GroupAdminPages
    extend ActiveSupport::Concern
    include AdminPages
    include MemberPages

    included do
      setup do
        travel_to Time.zone.local(2026, 6, 15, 12)
        nzffa_pricing
        settings("membership.placeholder_email_domain" => "trees.example.com")
        @home = Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: 100)
        @home_page = group_admin_page(@waikato, "secretary_reader_id" => @ann.id)
        @south_page = group_admin_page(@northland, {})
        @ann.update!(group_ids: [@waikato.id])
        @bo = person("Bo", [@waikato])
        @noemail = person("Una", [@waikato], email: "1234@trees.example.com")
        @cy = person("Cy") # last year's
        subscribe(@cy, 2025)
        @di = person("Di") # an older one
        subscribe(@di, 2022)
        @eve = person("Eve", [@northland])
        ActionMailer::Base.deliveries.clear
      end
    end

    def group_admin_page(group, fields)
      Page.create!(title: group.name, slug: group.name.parameterize, breadcrumb: group.name, status_id: 100, parent: @home).tap do |page|
        fields.each { |name, content| PageField.create!(page_id: page.id, name:, content: content.to_s) }
        group.update!(homepage: page)
      end
    end

    def person(name, groups = [], email: "#{name.downcase}@example.nz")
      RadiantReader::Reader.create!(forename: name, surname: "Grower", email:, password: "Pinewood7", password_confirmation: "Pinewood7",
                                    post_line1: "1 Road", post_city: "Rotorua", postcode: "3010", activated_at: Time.current)
                           .tap { _1.update!(group_ids: groups.map(&:id)) }
    end

    def subscribe(reader, year)
      sub = Subscription.new(reader:, begins_on: Date.new(year, 1, 1), expires_on: Date.new(year, 12, 31))
      sub.choices = { level: "0-10", main_group: @waikato.id }
      sub.save!
    end

    def set_field(page, name, content) = PageField.find_or_initialize_by(page_id: page.id, name:).update!(content: content.to_s)
    def field(page, name) = PageField.find_by(page_id: page.id, name:)&.content
    def at(path = "") = "/group_admin/#{@waikato.id}#{path}"
    def sent = ActionMailer::Base.deliveries
    def refused = assert_select("p.exception", /You are not a group member or you are not a secretary|isn't one of this group/)
  end
end
