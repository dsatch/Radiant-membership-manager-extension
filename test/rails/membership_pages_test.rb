require "rails/test_helper"
require "action_view/testing/resolvers"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # The registration, details and update pages: each the same as the old
  # one, set up like Specialty Timbers and like NZFFA, and what they save.
  class MembershipPagesTest < ActionDispatch::IntegrationTest
    include MemberPages

    NEW_READER = { "forename" => "Sam", "surname" => "Tane", "pdnlb" => "sam@example.nz", "email" => "",
                   "password" => "Totara99", "password_confirmation" => "Totara99", "post_line1" => "2 Rimu Street",
                   "post_city" => "Tauranga", "postcode" => "3110", "phone" => "07 555 1234" }.freeze

    def each_site
      %i[stnz nzffa].each do |site|
        site == :stnz ? like_stnz : like_nzffa
        yield site
      end
    end

    test "the spam trap is hidden without the site's styles, and the label is for the real email box" do
      each_site do
        [-> { get "/membership/register" }, -> { sign_in; get "/membership/update" }].each do |page|
          reset!
          page.call
          assert_select "input[name='reader[email]'][style='display: none'][autocomplete=off]", 1
          assert_select "input#pdnlb:not([style])", 1
          assert_select "label[for=pdnlb]", 1
          assert_select "label[for=reader_email]", 0
        end
      end
    end

    test "the registration form" do
      each_site do |site|
        assert_same_page(*both_ways { get "/membership/register" })
        assert_select "form[action='/membership/register'] input[name='reader[pdnlb]']"
        assert_select "#newsletter_box_newsletter[checked]", 1, site
        assert_select "#newsletter_box_non_members[checked]", 1, site
        assert_select ".floatbox", site == :nzffa ? 1 : 0
      end
    end

    test "the registration form at /become-a-member, and with the printable form" do
      each_site do
        # Specialty Timbers had no printable form.
        settings("membership.subscription_form_path" => (@site == :nzffa ? "/files/subscription-form.pdf" : nil))
        assert_same_page(*both_ways { get "/become-a-member" })
        assert_select "a[href='/files/subscription-form.pdf']", @site == :nzffa ? 1 : 0
      end
    end

    test "the registration form for someone signed in" do
      each_site { assert_same_page(*both_ways { sign_in; get "/membership/register" }) }
    end

    test "the registration form with mistakes" do
      # An address is needed only with a magazine (Dean, 24 December 2026).
      { stnz: "surname", nzffa: "postcode" }.each do |site, missing|
        site == :stnz ? like_stnz : like_nzffa
        assert_same_page(*both_ways { post "/membership/register", params: { reader: NEW_READER.merge(missing => "") } })
        assert_select "#errorExplanation h2", /prohibited this reader from being saved/
        post "/membership/register", params: { reader: NEW_READER.except("post_line1", "post_city", "postcode") }
        assert_equal site == :stnz, response.redirect?, site
      end
    end

    test "the update form, and with mistakes" do
      each_site do
        assert_same_page(*both_ways { sign_in; get "/membership/update" })
        assert_select "input#pdnlb[value='ann@example.nz']"
        assert_same_page(*both_ways { sign_in; post "/membership/update", params: { reader: { "surname" => "", "pdnlb" => "ann@example.nz" } } })
        # As the old reader model gave them: Rails 2.3's length check
        # counted a missing full name as too long.
        assert_select("#errorExplanation li") do |items|
          assert_equal ["Full name please enter a name", "Surname this must not be blank",
                        "Full name this is too long: 100 characters max"], items.map(&:text)
        end
      end
    end

    test "the details page, without the subscription" do
      settings("membership.features.subscription_on_details?" => "false")
      @ann.update!(membership_id: 4321)
      each_site do
        settings("membership.features.subscription_on_details?" => "false")
        assert_same_page(*both_ways { sign_in; get "/membership/details" }) if @site == :stnz
        sign_in
        get "/membership/details"
        assert_select "td b", "#{Radiant::Config['membership.member_id_label']}:"
        assert_includes response.body, "4321"
      end
    end

    test "registering: the reader, their newsletters and the activation email" do
      post "/membership/register", params: { reader: NEW_READER, newsletter_boxes: %w[newsletter] }
      sam = RadiantReader::Reader.find_by!(email: "sam@example.nz")
      assert_redirected_to "/membership/details/"
      assert_equal "Thanks for registering with STNZ. Subscribed to newsletter.", flash[:notice]
      assert_equal [@newsletter.id], sam.group_ids
      refute sam.activated?
      assert_equal ["sam@example.nz"], ActionMailer::Base.deliveries.map(&:to).flatten
      assert sam.membership_id
    end

    test "registering goes to the after-signup page when it's set" do
      settings("membership.after_signup_path" => "/join/registered")
      post "/membership/register", params: { reader: NEW_READER, newsletter_boxes: %w[newsletter non_members] }
      assert_redirected_to "/join/registered"
      assert_equal [@newsletter.id, @non_members.id].sort, RadiantReader::Reader.find_by!(email: "sam@example.nz").group_ids.sort
    end

    test "only the form's own fields are saved" do
      post "/membership/register", params: { reader: NEW_READER.merge("special_cases" => "107", "membership_id" => "1",
                                                                       "activated_at" => "2020-01-01") }
      sam = RadiantReader::Reader.find_by!(email: "sam@example.nz")
      assert_nil sam.special_cases
      assert_nil sam.activated_at
      refute_equal 1, sam.membership_id if @ann.membership_id
    end

    test "a filled-in trap field sends the form back, saving nothing" do
      post "/membership/register", params: { reader: NEW_READER.merge("email" => "bot@example.com") }
      assert_redirected_to "/membership/register"
      assert_nil RadiantReader::Reader.find_by(email: "sam@example.nz")
    end

    test "someone signed in goes to the update form instead" do
      sign_in
      post "/membership/register", params: { reader: NEW_READER }
      assert_redirected_to "/membership/update"
      assert_nil RadiantReader::Reader.find_by(email: "sam@example.nz")
    end

    test "a secretary registers someone, activated, without the activation email" do
      @ann.groups << @secretaries
      sign_in
      ActionMailer::Base.deliveries.clear
      post "/membership/register", params: { reader: NEW_READER }
      sam = RadiantReader::Reader.find_by!(email: "sam@example.nz")
      assert_redirected_to "/membership/register"
      assert_equal "Registration of Sam Tane was successful.", flash[:notice]
      assert sam.activated?
      assert_empty ActionMailer::Base.deliveries
    end

    test "another extension can say where a secretary goes next" do
      @ann.groups << @secretaries
      sign_in
      RadiantMembershipManager.next_for_secretary = ->(secretary) { "/next/#{secretary.id}" }
      post "/membership/register", params: { reader: NEW_READER }
      assert_redirected_to "/next/#{@ann.id}"
    ensure
      RadiantMembershipManager.next_for_secretary = nil
    end

    test "another extension can add to the details page, with or without the subscription" do
      region = Radiant::AdminUI.instance.account.membership_details.main
      paths = MembershipController.view_paths
      MembershipController.prepend_view_path(ActionView::FixtureResolver.new("another/_status.html.erb" => "<h2>Conference</h2>"))
      settings("membership.features.subscription_on_details?" => "false")
      sign_in
      get "/membership/details"
      assert_select "table > tr > td, table > tbody > tr > td", 1
      region << "another/status"
      get "/membership/details"
      assert_equal ["Conference"], css_select("td:nth-child(2) h2").map(&:text)
      settings("membership.features.subscription_on_details?" => "true")
      get "/membership/details"
      assert_equal %w[Subscription Conference], css_select("td:nth-child(2) h2").map(&:text)
    ensure
      MembershipController._view_paths = paths
      region.clear
    end

    test "updating details, and the newsletter" do
      sign_in
      post "/membership/update", params: { reader: { "forename" => "Anne", "surname" => "Smith", "pdnlb" => "anne@example.nz",
                                                     "post_line1" => "1 Tree Road", "post_city" => "Rotorua", "postcode" => "3010" },
                                           newsletter_boxes: %w[newsletter] }
      assert_redirected_to "/membership/details/"
      @ann.reload
      assert_equal ["Anne", "anne@example.nz", [@newsletter.id]], [@ann.forename, @ann.email, @ann.group_ids]
      assert @ann.valid_password?("Pinewood7"), "a blank password is kept"
    end

    test "the details and update pages need a reader" do
      get "/membership/details"
      assert_redirected_to "/account/login"
      get "/membership/update"
      assert_redirected_to "/account/login"
    end

    test "asked for by script, a page comes without the layout" do
      get "/membership/register", xhr: true
      assert_select "#page", 0
      get "/membership/register"
      assert_select "#page", 1
    end
  end
end
