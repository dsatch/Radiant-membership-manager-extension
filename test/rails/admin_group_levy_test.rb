require "rails/test_helper"
require_relative "../support/admin_pages"

module RadiantMembershipManager
  # A group's levy and Xero accounts on its edit page.
  class AdminGroupLevyTest < ActionDispatch::IntegrationTest
    include AdminPages

    setup do
      admin_sign_in
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      @members = RadiantReader::Group.create!(name: "Members")
      @branches = RadiantReader::Group.create!(name: "Branches", parent: @members)
      @north = RadiantReader::Group.create!(name: "Northland", parent: @branches)
      @fft = RadiantReader::Group.create!(name: "Farm Forestry Timbers", parent: @members)
      @nz = RadiantReader::Group.create!(name: "Magazine NZ", parent: @members)
      @other = RadiantReader::Group.create!(name: "Committee")
      MagazineTierRecord.create!(key: "nz", name: "New Zealand", group_id: @nz.id)
      Radiant::Config["membership.members_group_id"] = @members.id.to_s
    end

    def edit_params(group, levy)
      { group: { name: group.name, parent_id: group.parent_id }, subscription_group: levy }
    end

    test "the levy is on the edit page of a group a subscription can include, and no other" do
      SubscriptionGroupRecord.create!(group_id: @fft.id, annual_levy: 20, current_account_code: "4-1010",
                                      advance_account_code: "2-3010")
      get "/admin/readers/groups/#{@fft.id}/edit"
      assert_select "form #group + #group_levy, form #group_levy"
      assert_select "#group_levy input[name='subscription_group[annual_levy]'][value='20.0']"
      assert_select "#group_levy input[name='subscription_group[advance_account_code]'][value='2-3010']"
      assert_select "#group_levy input[name='subscription_group[admin_current_account_code]']", 0
      assert_select "#group_levy input[type=checkbox][name='subscription_group[active]'][checked]"

      get "/admin/readers/groups/#{@north.id}/edit"
      assert_select "#group_levy input[name='subscription_group[annual_levy]']:not([value])"
      [@branches, @nz, @other, @members].each do |group|
        get "/admin/readers/groups/#{group.id}/edit"
        assert_select "#group_levy", 0, group.name
      end
      get "/admin/readers/groups/new?parent_id=#{@branches.id}"
      assert_select "#group_levy", 0
    end

    test "with main groups, the admin levy's accounts are there too" do
      Radiant::Config["membership.features.main_group?"] = "true"
      get "/admin/readers/groups/#{@north.id}/edit"
      assert_select "#group_levy input[name='subscription_group[admin_current_account_code]']"
      assert_select "#group_levy input[name='subscription_group[admin_advance_account_code]']"
    end

    test "saving the group saves its levy" do
      put "/admin/readers/groups/#{@north.id}",
          params: edit_params(@north, annual_levy: "15.50", current_account_code: "4-1020", advance_account_code: "2-3020", active: "1")
      assert_response :redirect
      levy = SubscriptionGroupRecord.find_by!(group_id: @north.id)
      assert_equal [15.5, "4-1020", "2-3020", true], [levy.annual_levy.to_f, levy.current_account_code, levy.advance_account_code, levy.active]

      put "/admin/readers/groups/#{@north.id}", params: edit_params(@north, annual_levy: "15.50", current_account_code: "4-1020", advance_account_code: "", active: "0")
      assert_not levy.reload.active
      assert_nil levy.advance_account_code
    end

    test "a group with nothing entered gets no levy" do
      put "/admin/readers/groups/#{@north.id}", params: edit_params(@north, annual_levy: "", current_account_code: "", active: "1")
      assert_response :redirect
      assert_not SubscriptionGroupRecord.exists?(group_id: @north.id)
    end

    test "a refused levy saves nothing, the group included" do
      put "/admin/readers/groups/#{@north.id}",
          params: { group: { name: "Northland branch", parent_id: @branches.id }, subscription_group: { annual_levy: "15", active: "1" } }
      assert_response :unprocessable_entity
      assert_select "#group_levy .error", /Levy needs a Xero account code for its levy/
      assert_select "input[name='group[name]'][value='Northland branch']"
      assert_equal "Northland", @north.reload.name
      assert_not SubscriptionGroupRecord.exists?(group_id: @north.id)

      put "/admin/readers/groups/#{@north.id}", params: edit_params(@north, annual_levy: "-2", current_account_code: "4-1020")
      assert_select "#group_levy .error", /needs a levy of 0 or more/
    end

    test "deleting a group deletes its levy, and those of the groups below it" do
      [@north, @fft].each { SubscriptionGroupRecord.create!(group_id: _1.id, annual_levy: 20, current_account_code: "4-1010") }
      delete "/admin/readers/groups/#{@branches.id}"
      assert_not RadiantReader::Group.exists?(@north.id)
      assert_equal [@fft.id], SubscriptionGroupRecord.pluck(:group_id)
    end

    test "a refused group saves no levy" do
      put "/admin/readers/groups/#{@north.id}",
          params: { group: { name: "", parent_id: @branches.id }, subscription_group: { annual_levy: "15", current_account_code: "4-1020" } }
      assert_response :unprocessable_entity
      assert_not SubscriptionGroupRecord.exists?(group_id: @north.id)
    end

    test "a levy can't be posted for a group a subscription can't include" do
      put "/admin/readers/groups/#{@other.id}", params: edit_params(@other, annual_levy: "15", current_account_code: "4-1020")
      assert_response :redirect
      assert_not SubscriptionGroupRecord.exists?(group_id: @other.id)
    end
  end
end
