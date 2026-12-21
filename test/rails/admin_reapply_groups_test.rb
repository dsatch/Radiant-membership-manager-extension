require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # The "Re-apply subscription groups" button on the reader settings page.
  class AdminReapplyGroupsTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages

    setup do
      travel_to Date.new(2026, 6, 15)
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      nzffa_pricing
      @past = group("Past members")
      @non_renewed = group("Not renewed")
      @resigned = group("Resigned")
      settings("membership.past_members_group_id" => @past.id.to_s, "membership.non_renewed_members_group_id" => @non_renewed.id.to_s,
               "membership.resigned_group_id" => @resigned.id.to_s)
      admin_sign_in
      paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 2, 1),
                        level: "0-10", main_group: @waikato.id)
      @ann.update!(group_ids: [@non_renewed.id])
      @bo = reader("Bo")
      lapsed(@bo)
      @bo.update!(group_ids: [@members.id, @northland.id, @fft.id, @tgm["new_zealand"].id])
      @cy = reader("Cy")
      lapsed(@cy)
      @cy.update!(group_ids: [@members.id, @resigned.id])
    end

    def reader(name)
      RadiantReader::Reader.create!(forename: name, surname: "Grower", email: "#{name.downcase}@example.nz", password: "Pinewood7",
                                    password_confirmation: "Pinewood7", post_line1: "1 Road", post_city: "Rotorua", postcode: "3010")
    end

    def lapsed(reader)
      sub = Subscription.new(reader:, begins_on: Date.new(2025, 1, 1), expires_on: Date.new(2025, 12, 31))
      sub.choices = { level: "0-10", main_group: @northland.id }
      sub.save!
      Order.create!(subscription: sub, order_lines_attributes: [{ kind: "level", particular: "0 - 10ha", amount: 61 }],
                    paid_on: Date.new(2025, 1, 5), payment_method: "Cheque")
    end

    test "the settings page has the button, with the old wording" do
      get "/admin/reader_settings"
      assert_select "#membership_settings #reapply_subscription_groups" do
        assert_select "h3", "Remove expired subscriptions"
        assert_select "form[action='/admin/subscriptions/reapply_subscription_groups'][method=post] button", "Re-apply subscription groups"
      end
      settings("membership.members_group_id" => nil)
      get "/admin/reader_settings"
      assert_select "#reapply_subscription_groups", count: 0
      post "/admin/subscriptions/reapply_subscription_groups"
      assert_response :not_found
    end

    test "pressing it re-applies everyone's groups and shows the log" do
      post "/admin/subscriptions/reapply_subscription_groups"
      assert_response :ok
      assert_equal "text/plain", response.media_type
      assert_equal [@members.id, @waikato.id].sort, @ann.reload.group_ids.sort
      assert_equal [@fft.id, @non_renewed.id, @past.id].sort - [@fft.id], @bo.reload.group_ids.sort - [@fft.id]
      assert_not_includes @bo.group_ids, @northland.id
      assert_not_includes @bo.group_ids, @tgm["new_zealand"].id, "the magazine's groups too"
      assert_equal [@members.id, @resigned.id].sort, @cy.reload.group_ids.sort, "resigned readers are left alone"
      assert_match "to reader_id: #{@bo.id}", response.body
      assert_match "Rebuilding non-renewed members groups ...\nAdded 1 readers to non_renewed_members group\n", response.body
    end

    test "only administrators" do
      get "/admin/logout"
      admin_sign_in("designer", admin: false)
      post "/admin/subscriptions/reapply_subscription_groups"
      assert_redirected_to "/admin/pages"
      assert_includes @bo.reload.group_ids, @northland.id
    end
  end
end
