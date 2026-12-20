require "rails/test_helper"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # The subscription pages, each the same as the old one, set up like
  # Specialty Timbers and like NZFFA, apart from what was decided (see
  # MemberPages.changes).
  class SubscriptionPagesComparedTest < ActionDispatch::IntegrationTest
    include MemberPages

    setup { travel_to Date.new(2026, 6, 15) }

    def stnz_member
      stnz_pricing
      paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 1, 5),
                        level: "medium", groups: [@fft.id])
    end

    def nzffa_member
      nzffa_pricing
      paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 1, 5),
                        level: "11-40", main_group: @waikato.id, groups: [@fft.id, @eucalypts.id],
                        magazine: Magazine::Choice.new(tier: "australia", copies: 2))
    end

    { stnz: :stnz_member, nzffa: :nzffa_member }.each do |site, member|
      test "#{site}: the subscription page" do
        send(member)
        assert_same_page(*both_ways { sign_in; get "/subscriptions" })
        assert_select "ul li a", 2
      end

      test "#{site}: the renew form" do
        send(member)
        assert_same_page(*both_ways { sign_in; get "/subscriptions/renew" })
        assert_select "form.new_subscription"
        if site == :nzffa
          assert_equal %w[Waikato Eucalypt\ Action\ Group Farm\ Forestry\ Timbers], css_select("#subscription_main_group_id option").map(&:text)
          assert_select "#subscription_main_group_id option[selected]", "Waikato"
        end
      end

      test "#{site}: the add-features form" do
        send(member)
        assert_same_page(*both_ways { sign_in; get "/subscriptions/modify" })
        assert_select "form.edit_subscription #credit"
      end

      test "#{site}: the buy form, and an unpaid subscription's page" do
        send(:"#{site}_pricing")
        assert_same_page(*both_ways { sign_in; get "/subscriptions/new" })
        sign_in
        post "/subscriptions", params: { subscription: { level: site == :stnz ? "small" : "0-10" },
                                         commit: "Print and pay by direct credit" }
        assert_same_page(*both_ways { sign_in; get "/subscriptions" })
        assert_select "form[action='/subscriptions/cancel']", /Cancel Subscription/
      end
    end

    test "nzffa: the details page with the subscription" do
      nzffa_member
      assert_same_page(*both_ways { sign_in; get "/membership/details" })
      assert_select "h2", "Subscription"
    end

    # NZFFA's details, as its old print had them written in.
    NZFFA_LETTERHEAD = { "membership.logo_url" => "https://www.nzffa.org.nz/images/admin/nzffa_print_logo.png",
                         "membership.name" => "New Zealand Farm Forestry Association (Inc)",
                         "membership.postal_address" => "National Office\nPO Box 10349\nWaterloo Quay\nWellington 6140\nNew Zealand",
                         "membership.phone" => "+64 4 472 0432", "membership.fax" => "+64 4 473 6904",
                         "membership.contact_email" => "admin@nzffa.org.nz", "membership.website" => "https://www.nzffa.org.nz",
                         "membership.tax_label" => "GST#", "membership.tax_number" => "13-843-503" }.freeze

    # The print's letterhead and member details.
    def printed_top(page) = [page.first, canonical(Nokogiri::HTML(page.last).css("div.section").first(2).map(&:to_html).join)]

    test "the printed invoice's letterhead and member details" do
      nzffa_member
      settings(NZFFA_LETTERHEAD)
      @ann.update!(membership_id: 4321)
      new, old = both_ways { sign_in; get "/subscriptions/print" }
      assert_same_page(printed_top(new), printed_top(old))
      assert_includes old.last, "Wellington 6140"
      assert_includes old.last, "GST# 13-843-503"
      assert_includes old.last, "Nzffa Membership: 4321"
      assert_includes old.last, "Tick to receive the NZFFA newsletter"
    end

    test "the help link, when set" do
      stnz_pricing
      settings("membership.help_path" => "/membership/help")
      assert_same_page(*both_ways { sign_in; get "/subscriptions/new" })
      assert_select "span.help a[href='/membership/help']", "Help"
    end
  end
end
