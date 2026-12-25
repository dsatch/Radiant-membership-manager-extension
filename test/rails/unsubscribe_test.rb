require "rails/test_helper"
require_relative "../support/group_admin_pages"

module RadiantMembershipManager
  # The unsubscribe link: which emails have it, and what it does.
  class UnsubscribeTest < ActionDispatch::IntegrationTest
    include GroupAdminPages

    setup do
      @bo.groups << @newsletter
      @message = RadiantReader::Message.create!(subject: "Field day", body: "Come")
    end

    def link(mail) = Nokogiri::HTML(mail.body.decoded).css("a").map { _1["href"] }.find { _1.include?("/membership/unsubscribe/") }
    def subscribed?(reader) = RadiantReader::Reader.find(reader.id).group_ids.include?(@newsletter.id)

    def group_admin_send
      sign_in
      post at("/messages"), params: { message: { subject: "Hello", body: "Come along", group_admin_list: "index" } }
      post at("/messages/#{RadiantReader::Message.unscoped.maximum(:id)}/deliver")
      sent.index_by { _1.to.first }
    end

    def admin_send(option)
      admin_sign_in
      sent.clear
      post "/admin/readers/messages/#{@message.id}/deliver", params: { delivery: option, group_ids: [@waikato.id] }
      sent.index_by { _1.to.first }
    end

    test "group messages have the link, in the email and its headers, for those subscribed" do
      mails = group_admin_send
      bo = mails.fetch("bo@example.nz")
      assert_match %r{\Ahttps://trees.example.com/membership/unsubscribe/}, link(bo)
      assert_equal "<#{link(bo)}>", bo["List-Unsubscribe"].value
      assert_equal "List-Unsubscribe=One-Click", bo["List-Unsubscribe-Post"].value
      assert_match "You get this because you receive newsletters from", bo.body.decoded
      # Ann isn't subscribed, but as a group admin gets it anyway.
      ann = mails.fetch("ann@example.nz")
      assert_nil link(ann)
      assert_nil ann["List-Unsubscribe"]
    end

    test "an administrator's message has it only when sent to newsletter subscribers" do
      mails = admin_send("newsletter_and_selected_groups")
      assert_equal ["bo@example.nz"], mails.keys
      assert link(mails.values.first)
      assert mails.values.first["List-Unsubscribe"]
      %w[selected_groups all].each do |option|
        mail = admin_send(option).fetch("bo@example.nz")
        assert_nil link(mail), option
        assert_nil mail["List-Unsubscribe"], option
      end
    end

    test "the footer goes inside the layout, and there are no headers without https" do
      Layout.create!(name: "email", content: "<html><body><r:content /><hr></body></html>")
      settings("membership.website" => "http://trees.example.com")
      bo = group_admin_send.fetch("bo@example.nz")
      assert_match %r{<hr><p style="font-size: 85%">.*Unsubscribe</a></p>\n</body></html>}m, bo.body.decoded
      assert_nil bo["List-Unsubscribe"]
    end

    test "opening the link changes nothing; its button unsubscribes, without signing in" do
      path = URI(UnsubscribeLink.url(@bo)).path
      get path
      assert_response :ok
      assert_select "form#unsubscribe[action='#{path}'][method=post] input[type=submit][value=Unsubscribe]"
      assert_no_match(/bo@example|Bo Grower/, response.body)
      assert_equal "noindex", response.headers["X-Robots-Tag"]
      assert subscribed?(@bo)
      post path
      assert_response :ok
      assert_select "h1", "Unsubscribed"
      assert_no_match(/bo@example|Bo Grower/, response.body)
      assert_not subscribed?(@bo)
      assert_includes RadiantReader::Reader.find(@bo.id).group_ids, @waikato.id, "still a member"
      post path
      assert_response :ok, "again does no harm"
      get "/account/edit_profile"
      assert_redirected_to "http://www.example.com/account/login", "not signed in"
    end

    test "an email program's own button works, without the page's form token" do
      protection = ActionController::Base.allow_forgery_protection
      ActionController::Base.allow_forgery_protection = true
      post URI(UnsubscribeLink.url(@bo)).path, params: { "List-Unsubscribe" => "One-Click" }
      assert_response :ok
      assert_not subscribed?(@bo)
    ensure
      ActionController::Base.allow_forgery_protection = protection
    end

    test "a made-up or changed link does nothing" do
      path = URI(UnsubscribeLink.url(@bo)).path
      ["/membership/unsubscribe/#{@bo.id}", "#{path}x", "/membership/unsubscribe/#{@bo.signed_id(purpose: :other)}"].each do |bad|
        get bad
        assert_response :not_found
        post bad
        assert_response :not_found
      end
      assert subscribed?(@bo)
      settings("membership.newsletter_group_id" => nil)
      post path
      assert_response :not_found
    end
  end
end
