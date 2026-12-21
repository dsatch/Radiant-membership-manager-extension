require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # NZFFA's delivery options on a message's page, through the reader
  # extension's hook (each option's rules are tested in MessageRecipients').
  class AdminMessageOptionsTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages

    setup do
      travel_to Date.new(2026, 6, 15)
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      nzffa_pricing
      # The newsletter group comes with the set-up.
      @non_renewed = group("Not renewed")
      settings("membership.non_renewed_members_group_id" => @non_renewed.id.to_s)
      admin_sign_in
      paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 2, 1),
                        level: "0-10", main_group: @waikato.id)
      @ann.update!(group_ids: [@members.id, @waikato.id, @newsletter.id])
      @bo = reader("Bo", [@non_renewed])
      subscribe(@bo, 2025)
      @cy = reader("Cy", [@waikato], disallow_renewal_mails: true)
      @di = reader("Di", [@waikato])
      subscribe(@di, 2027)
      @eve = reader("Eve", [@waikato])
      @message = RadiantReader::Message.create!(subject: "Field day", body: "Come")
      ActionMailer::Base.deliveries.clear
    end

    def reader(name, groups, **attrs)
      RadiantReader::Reader.create!(forename: name, surname: "Grower", email: "#{name.downcase}@example.nz", password: "Pinewood7",
                                    password_confirmation: "Pinewood7", post_line1: "1 Road", post_city: "Rotorua", postcode: "3010",
                                    activated_at: Time.current, **attrs).tap { _1.update!(group_ids: groups.map(&:id)) }
    end

    def subscribe(reader, year)
      sub = Subscription.new(reader:, begins_on: Date.new(year, 1, 1), expires_on: Date.new(year, 12, 31))
      sub.choices = { level: "0-10", main_group: @waikato.id }
      sub.save!
      Order.create!(subscription: sub, order_lines_attributes: [{ kind: "level", particular: "0 - 10ha", amount: 61 }],
                    paid_on: Date.new(year - 1, 12, 1), payment_method: "Cheque")
    end

    def send_with(option, groups = [@waikato])
      ActionMailer::Base.deliveries.clear
      post "/admin/readers/messages/#{@message.id}/deliver", params: { delivery: option, group_ids: groups.map(&:id) }
      assert_redirected_to "/admin/readers/messages/#{@message.id}"
      ActionMailer::Base.deliveries.flat_map(&:to).sort
    end

    test "the message page offers the options, with the old wording, as the settings allow" do
      get "/admin/readers/messages/#{@message.id}"
      assert_select "label[for=delivery_to_newsletter_and_selected_groups]", /Selected groups who are subscribed to newsletter\.\.\./
      assert_select "label[for=delivery_to_selected_groups_current_members_only]", /Selected groups but only current members\.\.\./
      assert_select "label[for=delivery_to_selected_groups_including_non_renewed]", /Selected groups including non-renewed members\.\.\./
      assert_select "input#delivery_to_selected_groups_wo_disallowed_renewal_mails[type=radio][value=selected_groups_wo_disallowed_renewal_mails]"
      # After "Selected groups...", as on NZFFA's page.
      assert_equal %w[selected_groups newsletter_and_selected_groups selected_groups_current_members_only
                      selected_groups_including_non_renewed selected_groups_wo_disallowed_renewal_mails],
                   css_select(".radio_group input[type=radio]").map { _1["value"] }.last(5)

      settings("membership.newsletter_group_id" => nil, "membership.non_renewed_members_group_id" => nil)
      get "/admin/readers/messages/#{@message.id}"
      assert_select "#delivery_to_newsletter_and_selected_groups", count: 0
      assert_select "#delivery_to_selected_groups_including_non_renewed", count: 0
      assert_select "#delivery_to_selected_groups_current_members_only"
    end

    test "each option sends to its readers in the selected groups, and the send is recorded" do
      assert_equal ["ann@example.nz"], send_with("newsletter_and_selected_groups")
      assert_equal [[@waikato.id]], @message.reader_message_deliveries.map(&:target_group_ids)
      assert_equal "Message delivered", flash[:notice]
      assert_equal ["ann@example.nz"], send_with("selected_groups_current_members_only")
      assert_equal ["ann@example.nz", "bo@example.nz"], send_with("selected_groups_including_non_renewed")
      assert_equal ["ann@example.nz", "eve@example.nz"], send_with("selected_groups_wo_disallowed_renewal_mails")
      assert_equal [], send_with("selected_groups_current_members_only", [])
      assert_equal "No readers matched the given targetting rules", flash[:notice], "as NZFFA's page said"
      assert_nil flash[:error]
      assert_equal 4, @message.reload.reader_message_deliveries.count, "nothing recorded"
    end
  end
end
