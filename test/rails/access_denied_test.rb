require "rails/test_helper"
require_relative "../support/group_admin_pages"

module RadiantMembershipManager
  # Someone turned away from a members-only page is shown the way in.
  class AccessDeniedTest < ActionDispatch::IntegrationTest
    include GroupAdminPages

    setup do
      @news = Page.create!(title: "News", slug: "news", breadcrumb: "News", status_id: 100, parent: @home_page)
      @news.parts.create!(name: "body", content: "Members' news")
      @news.groups << @waikato
    end

    def open_page(email)
      reset!
      sign_in email
      get "/waikato/news"
    end

    def assert_way_in
      assert_select ".groups_with_access li", /Waikato/
      assert_select "#membership_access a[href='/subscriptions']", "Join, renew or change your membership"
      refute_match "Members&#39; news", response.body
      refute_match "Members' news", response.body
    end

    test "a past member can renew" do
      Order.create!(subscription: Subscription.find_by!(reader: @cy), amount: 100, paid_on: Date.new(2025, 1, 5), payment_method: "Online")
      open_page "cy@example.nz"
      assert_way_in
      get "/subscriptions"
      assert_select "a[href='/subscriptions/renew']", 1
    end

    test "someone who was never a member, and a member of another group, too" do
      person("Zoe")
      ["zoe@example.nz", "eve@example.nz"].each do |email|
        open_page email
        assert_way_in
      end
    end

    test "a member of the group sees the page" do
      open_page "bo@example.nz"
      assert_equal "Members' news", response.body
    end

    test "no link for a group that doesn't come with membership, a hidden one, or without a members group" do
      @news.update!(group_ids: [@secretaries.id])
      open_page "cy@example.nz"
      assert_select ".groups_with_access li", 1
      assert_select "#membership_access", 0

      @news.update!(group_ids: [@waikato.id])
      settings("reader.directory_visibility" => "none")
      get "/waikato/news"
      assert_select "p.exception"
      assert_select "#membership_access", 0

      settings("reader.directory_visibility" => "private", "membership.members_group_id" => "")
      get "/waikato/news"
      assert_select ".groups_with_access li", 1
      assert_select "#membership_access", 0
    end
  end
end
