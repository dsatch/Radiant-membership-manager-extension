require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"
require_relative "../support/guide_answers"

module RadiantMembershipManager
  # Whether members have numbers of their own, or go by their reader id
  # (membership.own_member_numbers?; Dean, 27 December 2026).
  class MemberNumbersTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages
    include GuideAnswers

    setup do
      travel_to Date.new(2026, 6, 15)
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      stnz_pricing
      settings("membership.short_name" => "EG", "membership.member_id_label" => "Member ID")
      own false
    end

    def own(on) = settings("membership.own_member_numbers?" => on.to_s)
    def email(name) = "#{name}-#{SecureRandom.hex(3)}@example.nz"

    def person(name = "Cy", **fields)
      RadiantReader::Reader.create!(forename: name, surname: "Lee", email: email(name), password: "Pinewood7",
                                    password_confirmation: "Pinewood7", post_line1: "1 Road", post_city: "Rotorua", postcode: "3010", **fields)
    end

    def subscribe = paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 2, 1),
                                      level: "medium", groups: [@fft.id])

    test "without their own numbers, people go by their reader id and are given no other" do
      cy = person
      assert_nil cy.membership_id
      assert_equal cy.id, cy.member_number
      assert_equal cy, RadiantReader::Reader.find_by_member_number(" #{cy.id} ")
      cy.update_columns(membership_id: 900)
      assert_equal cy.id, cy.member_number, "one from before is kept, but not shown"
      assert_nil RadiantReader::Reader.find_by_member_number("900")
      assert person("Di").valid?, "having no number isn't having the same one"
    end

    test "the admin and reports then have one ID" do
      admin_sign_in
      @ann.update_columns(membership_id: 900)
      @ann.update!(group_ids: [@members.id, @fft.id])
      order = subscribe.order
      get "/admin/readers"
      assert_equal %w[ID Name], css_select("table thead tr th").first(2).map { _1.text.strip }
      get "/admin/readers/#{@ann.id}/edit"
      assert_select "#reader_membership_id, label[for=reader_membership_id]", 0
      get "/admin/readers/groups/#{@fft.id}"
      assert_select "table#orders th", "ID"
      assert_select "table#orders td.nzffa_id", @ann.id.to_s

      payment = ReportData.payment(order)
      assert_equal ["member_id", @ann.id], Payments.new(organisation: RadiantMembershipManager.organisation).rows([payment]).map(&:first)
      get "/admin/reports/members"
      rows = CSV.parse(response.body)
      assert_equal %w[id forename surname], rows.first.first(3)
      assert_equal [@ann.id.to_s, "Ann", "Smith"], rows.find { _1[0] == @ann.id.to_s }.first(3)
      assert_equal [rows.first.size], rows.map(&:size).uniq
      assert_not_includes response.body, "900"
    end

    test "with their own, each is the next, and never one that's been used" do
      own true
      cy = person(membership_id: 500)
      assert_equal 500, cy.member_number
      assert_equal cy, RadiantReader::Reader.find_by_member_number("500")
      di = person("Di")
      assert_equal 501, di.member_number
      di.destroy
      assert_equal 502, person("Ed").member_number, "Di's isn't given again"
      person("Fay", membership_id: 700).destroy
      assert_equal 701, person("Gus").member_number
    end

    test "a wrong number that's put right doesn't move the rest on" do
      own true
      cy = person(membership_id: 50)
      cy.update!(membership_id: 99_999)
      cy.update!(membership_id: 51)
      assert_equal 52, person("Di").member_number
    end

    test "administrators can type a number, or leave it for the next" do
      own true
      admin_sign_in
      cy = person(membership_id: 500)
      get "/admin/readers/#{cy.id}/edit"
      assert_select "input#reader_membership_id[value='500']"
      put "/admin/readers/#{cy.id}", params: { reader: { membership_id: "1234" } }
      assert_equal 1234, cy.reload.membership_id
      put "/admin/readers/#{@ann.id}", params: { reader: { membership_id: "1234" } }
      assert_response :unprocessable_entity
      assert_not_equal 1234, @ann.reload.membership_id
      %w[abc 0 -4 1.5].each do |typed|
        put "/admin/readers/#{cy.id}", params: { reader: { membership_id: typed } }
        assert_equal 1234, cy.reload.membership_id, typed
      end
      put "/admin/readers/#{cy.id}", params: { reader: { membership_id: "" } }
      assert_equal 1235, cy.reload.membership_id, "blank: the next"
    end

    test "someone from before gets a number with their next subscription" do
      @ann.update_columns(membership_id: nil)
      subscribe
      assert_nil @ann.reload.membership_id
      own true
      subscribe
      assert_equal @ann.reload.membership_id, @ann.member_number
      assert @ann.member_number
    end

    test "the guided setup asks, and turns it on" do
      LevelRecord.update_all(active: false)
      guide = SetupGuide.new
      assert_equal ["Choose one to go on."], guide.problems("numbers")
      guide.save("numbers", { "numbers" => "yes" })
      assert_empty guide.problems("numbers")
      assert_equal "true", guide.settings["membership.own_member_numbers?"]
      guide.save("numbers", { "numbers" => "no" })
      assert_not guide.settings.key?("membership.own_member_numbers?"), "it's off already"
      admin_sign_in
      get "#{GUIDE}/organisation"
      put "#{GUIDE}/organisation", params: { go: "next", name: "Example Growers", short_name: "EG" }
      put "#{GUIDE}/contact", params: { go: "next", website: "https://growers.example.org", contact_email: "office@growers.example.org" }
      put "#{GUIDE}/charge", params: { go: "next", charge: "invoice" }
      put "#{GUIDE}/approval", params: { go: "next", approval: "no" }
      get "#{GUIDE}/numbers"
      assert_select "h1", "Do your members already have numbers?"
      assert_select "input[name=numbers]", 2
    end
  end
end
