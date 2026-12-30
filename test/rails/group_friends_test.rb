require "rails/test_helper"
require_relative "../support/group_admin_pages"
require "minitest/mock"

module RadiantMembershipManager
  # A group's friends: registered, but not members of it.
  class GroupFriendsTest < ActionDispatch::IntegrationTest
    include GroupAdminPages

    Group = RadiantReader::Group
    Reader = RadiantReader::Reader

    setup do
      settings("membership.features.group_friends?" => "true")
      @friends = GroupFriends.create!(@waikato)
      @fay = person("Fay", [@friends, @newsletter])
    end

    def register(**fields)
      newsletter = fields.delete(:newsletter)
      post at("/friends"), params: { reader: { forename: "Gus", surname: "Pine", email: "gus@example.nz", post_line1: "2 Road",
                                               post_city: "Taupo", postcode: "3330", **fields }, newsletter: }.compact
    end

    def paid(reader, begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), group: @waikato)
      sub = Subscription.new(reader:, begins_on:, expires_on:)
      sub.choices = { level: "0-10", main_group: group.id }
      sub.save!
      Order.create!(subscription: sub, order_lines_attributes: [{ kind: "level", particular: "0 - 10ha", amount: 61 }],
                    paid_on: begins_on, payment_method: "Cheque")
    end

    def groups(reader) = Reader.find(reader.id).group_ids

    test "a friends group leaves its group as it was: one to choose, with a levy and group admin pages" do
      assert_equal ["Waikato Friends", @waikato.id, true], [@friends.name, @friends.parent_id, @friends.friends?]
      tree = Pricing.new.tree
      assert tree.leaf?(tree.find(@waikato.id))
      assert_nil tree.find(@friends.id)
      assert_equal [@friends.id], tree.friends_ids([@waikato.id, @northland.id])
      assert GroupLevy.new(@waikato).offered?
      assert_not GroupLevy.new(@friends).offered?
      assert AdministeredGroups.has_pages?(@waikato)
      assert_not AdministeredGroups.has_pages?(@friends)
      assert_nothing_raised { Pricing.new.subscription_groups }
      @friends.update!(homepage: @home_page)
      assert_equal [@waikato], AdministeredGroups.administered_by(@ann)
      sign_in
      get "/group_admin/#{@friends.id}"
      refused
    end

    test "a friend who pays for the group becomes a member, and a friend of another group stays one" do
      south = GroupFriends.create!(@northland)
      @fay.groups << south
      paid(@fay)
      assert_includes groups(@fay), @waikato.id
      assert_not_includes groups(@fay), @friends.id
      assert_includes groups(@fay), south.id
    end

    test "put in the group by hand, they stop being a friend, whichever is ticked first" do
      @fay.group_ids = [@friends.id, @waikato.id]
      assert_equal [@waikato.id], groups(@fay)
      gil = person("Gil", [@waikato, @friends])
      assert_equal [@waikato.id], groups(gil)
    end

    test "a member or past member can't be put back with the friends; someone who never paid can" do
      @bo.groups << @friends
      assert_equal [@waikato.id], groups(@bo)
      hal = person("Hal")
      paid(hal, begins_on: Date.new(2024, 1, 1), expires_on: Date.new(2024, 12, 31))
      hal.groups << @friends
      assert_empty groups(hal)
      @cy.groups << @friends # an old subscription, never paid
      assert_equal [@friends.id], groups(@cy)
      paid(hal, begins_on: Date.new(2027, 1, 1), expires_on: Date.new(2027, 12, 31), group: @northland)
      assert_not GroupFriends.joined?(hal.id, @northland), "not until it starts"
    end

    test "re-applying keeps friends, and ends a friendship with a group joined or left" do
      past = group("Past members")
      settings("membership.past_members_group_id" => past.id.to_s)
      ida = person("Ida")
      paid(ida, begins_on: Date.new(2024, 1, 1), expires_on: Date.new(2024, 12, 31))
      RadiantReader::Membership.insert({ reader_id: ida.id, group_id: @friends.id }) # as if from before the rule
      admin_sign_in
      post "/admin/subscriptions/reapply_subscription_groups"
      assert_response :ok
      assert_equal [@friends.id, @newsletter.id].sort, groups(@fay).sort
      assert_equal [past.id], groups(ida)
    end

    test "the button is hidden until a subscription has been paid for" do
      admin_sign_in
      Order.destroy_all
      get "/admin/reader_settings"
      assert_select "#reapply_subscription_groups form", count: 0
      assert_select "#reapply_not_yet", /appears once a subscription has been paid for/
      post "/admin/subscriptions/reapply_subscription_groups"
      assert_response :not_found
      assert_includes groups(@bo), @waikato.id
      paid(@di)
      get "/admin/reader_settings"
      assert_select "#reapply_subscription_groups form button", "Re-apply subscription groups"
    end

    test "group admins see and download their own group's friends" do
      sign_in
      get at("/friends")
      assert_select "h2", "Waikato Friends"
      assert_select "tbody tr", 1
      assert_select "td", "fay@example.nz"
      get at("/friends.csv")
      assert_match "fay@example.nz", response.body
      get at("/email_friends")
      assert_select "#addresses", /fay@example.nz/
      get at
      assert_select "a[href='#{at("/friends")}']", "Friends"
      assert_select "td", { text: "fay@example.nz", count: 0 }
      get "/group_admin/#{@northland.id}/friends"
      refused
      set_field(@south_page, "secretary_reader_id", @ann.id)
      get "/group_admin/#{@northland.id}/friends"
      assert_response :not_found, "no friends group"
      get "/group_admin/#{@northland.id}"
      assert_select "a", { text: "Friends", count: 0 }
    end

    test "switched off, there's nothing about friends, but the groups stay apart" do
      settings("membership.features.group_friends?" => "false")
      sign_in
      get at
      assert_select "a", { text: "Friends", count: 0 }
      [at("/friends"), at("/friends/new"), at("/email_friends")].each do |path|
        get path
        assert_response :not_found, path
      end
      assert_nil Pricing.new.tree.find(@friends.id)
      paid(@fay)
      assert_not_includes groups(@fay), @friends.id
    end

    test "registering a friend: active, in the friends and newsletter groups, and emailed a password link" do
      sign_in
      get at("/friends/new")
      assert_select "input#newsletter[checked]"
      assert_select "label[for=newsletter]", "They've agreed to receive newsletters"
      register(newsletter: "1")
      assert_redirected_to at("/friends")
      gus = Reader.find_by!(email: "gus@example.nz")
      assert gus.activated?
      assert_equal [@friends.id, @newsletter.id, @non_members.id].sort, gus.group_ids.sort, "in the Registered group too"
      assert_nil gus.clear_password.presence
      assert_equal 1, sent.size
      mail = sent.last
      assert_equal [["gus@example.nz"], "You're now a friend of Waikato"], [mail.to, mail.subject]
      link = Nokogiri::HTML(mail.body.decoded).css("a").first["href"]
      assert_match %r{\Ahttps://trees.example.com/account/repassword/#{gus.id}/}, link

      # Their link works: they choose a password and are signed in.
      reset!
      get URI(link).path
      assert_select "input[name='reader[password]']"
      put "/account/password_reset", params: { id: gus.id, confirmation_code: gus.perishable_token,
                                               reader: { password: "Kahikatea9", password_confirmation: "Kahikatea9" } }
      assert_response :redirect
      assert gus.reload.valid_password?("Kahikatea9")
    end

    test "without the newsletter box they aren't subscribed; bad and taken details come back" do
      sign_in
      register
      assert_equal [@friends.id, @non_members.id].sort, Reader.find_by!(email: "gus@example.nz").group_ids.sort
      assert_no_difference -> { Reader.count } do
        register(email: "bo@example.nz")
        assert_response :unprocessable_entity
        assert_match "already registered. Ask an administrator", response.body
        assert_select "input#newsletter:not([checked])"
        register(email: "new@example.nz", surname: "")
        assert_response :unprocessable_entity
      end
      register(email: "ned@example.nz", group_ids: [@northland.id], activated_at: nil)
      assert_equal [@friends.id, @non_members.id].sort, Reader.find_by!(email: "ned@example.nz").group_ids.sort, "only the form's own fields"
    end

    test "a friend who can't be emailed is still registered, and it says so" do
      sign_in
      MembershipMailer.stub(:friend_registered, ->(*, **) { raise "no mail server" }) { register }
      follow_redirect!
      assert_match "email to gus@example.nz couldn&#39;t be sent", response.body
      assert Reader.exists?(email: "gus@example.nz")
    end

    test "only the group's group admins register or remove friends" do
      sign_in("bo@example.nz")
      assert_no_difference(-> { Reader.count }) { register }
      delete at("/friends/#{@fay.id}")
      assert_includes groups(@fay), @friends.id
    end

    test "editing and removing a friend" do
      sign_in
      get at("/edit/#{@fay.id}")
      assert_response :ok
      assert_select "input[name='roles[]']", count: 0
      assert_select "form[action='#{at("/friends/#{@fay.id}")}'] button", "Remove from friends"
      delete at("/friends/#{@fay.id}")
      assert_redirected_to at("/friends")
      assert_equal [@newsletter.id], groups(@fay)
      delete at("/friends/#{@bo.id}")
      assert_response :not_found
      get at("/edit/#{@bo.id}")
      assert_select "#remove_friend, form[action*='/friends/']", count: 0
    end

    test "messages to friends go to subscribed friends and the group admins, and aren't listed for members" do
      person("Kim", [@friends]) # not subscribed
      sign_in
      get at("/messages/new?list=friends")
      assert_select "input#list_friends[checked]"
      assert_select "label[for=list_friends]", "Friends (2)"
      post at("/messages"), params: { message: { subject: "Open day", body: "Come along", group_admin_list: "friends" } }
      message = RadiantReader::Message.unscoped.where.not(group_admin_group_id: nil).last
      post at("/messages/#{message.id}/deliver")
      assert_equal %w[ann@example.nz fay@example.nz], sent.flat_map(&:to).sort
      assert_not message.reload.published?
      assert_empty message.reader_message_deliveries.last.target_group_ids
    end

    test "a group without friends can't be written to as one" do
      @friends.destroy
      sign_in
      post at("/messages"), params: { message: { subject: "Open day", body: "Come along", group_admin_list: "friends" } }
      assert_response :unprocessable_entity
    end

    test "a message to friends includes only a page friends can see" do
      page = ->(title, *groups) {
        Page.create!(title:, slug: title.parameterize, breadcrumb: title, status_id: 100, parent: @home_page).tap do |p|
          groups.each { RadiantReader::Permission.create!(group: _1, permitted: p) }
        end
      }
      open, members, friends = page.("Open"), page.("Members news", @waikato), page.("Friends news", @friends)
      sign_in
      get at("/messages/new")
      assert_select "option[value='#{open.id}']", "Open (#{open.path})"
      assert_select "option[value='#{members.id}']", /only members can see it/
      assert_select "option[value='#{friends.id}']", /only friends can see it/
      write = ->(list, p) { post at("/messages"), params: { message: { subject: "News", body: "Hi", group_admin_list: list, group_admin_page_id: p.id } }; response.status }
      assert_equal [303, 303, 422], [open, friends, members].map { write.("friends", _1) }
      assert_match "The people this message is for can&#39;t see that page", response.body
      assert_equal [303, 303, 422], [open, members, friends].map { write.("index", _1) }
    end

    test "administrators add a friends group from a group's page" do
      admin_sign_in
      get "/admin/readers/groups/#{@northland.id}"
      assert_select "#group_friends form[action='/admin/readers/groups/#{@northland.id}/friends'] button", "Add a friends group"
      post "/admin/readers/groups/#{@northland.id}/friends"
      added = GroupFriends.group_for(@northland)
      assert_redirected_to "/admin/readers/groups/#{added.id}"
      follow_redirect!
      assert_select "#group_friends a", "Northland"
      get "/admin/readers/groups/#{@northland.id}"
      assert_select "#group_friends a", added.name
      assert_no_difference -> { Group.count } do
        post "/admin/readers/groups/#{@northland.id}/friends"
        post "/admin/readers/groups/#{@waikato.parent.id}/friends" if @waikato.parent
      end
      get "/admin/logout"
      admin_sign_in("designer", admin: false)
      assert_no_difference(-> { Group.count }) { post "/admin/readers/groups/#{@fft.id}/friends" }
    end

    test "an administrator who ticks a member as a friend is told why it didn't stay" do
      admin_sign_in
      put "/admin/readers/#{@bo.id}", params: { reader: { forename: "Bo", group_ids: ["", @waikato.id, @friends.id] } }
      assert_equal [@waikato.id], groups(@bo)
      follow_redirect!
      assert_match "added to Waikato Friends, because", response.body
      put "/admin/readers/#{@eve.id}", params: { reader: { group_ids: ["", @northland.id, @friends.id] } }
      assert_equal [@northland.id, @friends.id].sort, groups(@eve).sort
      follow_redirect!
      assert_no_match "because they", response.body
    end

    test "an address is needed only to join, and only where every member is posted a magazine" do
      bare = Reader.new(forename: "Lou", surname: "Grower", email: "lou@example.nz", password: "Pinewood7", password_confirmation: "Pinewood7")
      assert bare.valid?, "not to register"
      bare.joining = true
      assert bare.valid?, "not where they choose whether to have it"
      settings("membership.magazine.member_pricing" => "tier")
      assert_not bare.valid?
      settings("membership.features.magazine?" => "false")
      assert bare.valid?, bare.errors.full_messages.to_sentence
    end
  end
end
