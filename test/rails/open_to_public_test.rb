require "rails/test_helper"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # What a site still being set up shows people who register or subscribe.
  class OpenToPublicTest < ActionDispatch::IntegrationTest
    include MemberPages

    setup { like_stnz }
    teardown { settings("reader.allow_registration?" => true) }

    def register
      post "/membership/register", params: { reader: { forename: "Sam", surname: "Tane", pdnlb: "sam@example.nz", email: "",
                                                       password: "Totara99", password_confirmation: "Totara99" } }
    end

    def assert_closed
      %w[/membership/register /become-a-member].each do |path|
        get path
        assert_response :forbidden, path
        assert_select "h2", "Registration isn't open yet"
        assert_select "form[action='/membership/register']", 0
      end
      assert_no_difference(-> { RadiantReader::Reader.count }) { register }
      assert_response :forbidden
    end

    test "registration is closed while the setting is off" do
      settings("reader.allow_registration?" => false, "membership.contact_email" => "office@trees.example.com")
      assert_closed
      assert_select "a[href='mailto:office@trees.example.com']"
      assert_select "a", "Sign in here"
      settings("reader.allow_registration?" => true)
      assert_difference(-> { RadiantReader::Reader.count }) { register }
    end

    test "registration is closed until there's an activation email and a website address" do
      RadiantReader::Message.where(function_id: "activation").destroy_all
      assert_closed
      RadiantReader::Message.create!(subject: "Activate", body: "Go", function_id: "activation")
      get "/membership/register"
      assert_response :ok
      Radiant::Config.find_by!(key: "membership.website").destroy!
      Radiant::Config.initialize_cache
      assert_closed
    end

    test "a secretary can register people while it's closed" do
      settings("reader.allow_registration?" => false)
      secretary = RadiantReader::Reader.find_by!(email: "ann@example.nz")
      secretary.groups << RadiantReader::Group.find(RadiantMembershipManager.organisation.secretary_group_id)
      sign_in
      get "/membership/register"
      assert_response :ok
      assert_difference(-> { RadiantReader::Reader.count }) { register }
    end

    test "subscriptions are closed until there's a level to buy" do
      stnz_pricing
      sign_in
      get "/subscriptions/new"
      assert_response :ok
      LevelRecord.update_all(active: false)
      get "/subscriptions/new"
      assert_response :forbidden
      assert_select "h2", "Subscriptions aren't open yet"
      post "/subscriptions", params: { subscription: { level: "x" } }
      assert_response :forbidden
      post "/subscriptions/quote_new", params: { subscription: { level: "x" } }
      assert_response :forbidden
    end
  end
end
