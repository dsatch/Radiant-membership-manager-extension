require "rails/test_helper"
require "action_view/testing/resolvers"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # Registering, contact details and the account page: the reader's pages,
  # with what the membership manager adds (MemberAccounts and the account
  # regions).
  class MembershipPagesTest < ActionDispatch::IntegrationTest
    include MemberPages

    ACCOUNT = "http://www.example.com/account"

    def each_site
      %i[stnz nzffa].each do |site|
        site == :stnz ? like_stnz : like_nzffa
        yield site
      end
    end

    def sam = RadiantReader::Reader.find_by!(email: "sam@example.nz")
    def make_secretary = @ann.groups << @secretaries
    def update(fields, **others) = put("/directory/readers/#{@ann.id}", params: { reader: fields }.merge(others))

    test "the old addresses, and the reader's own, go to the one form or page, keeping any message" do
      { "/membership/register" => "/become-a-member", "/account/register" => "/become-a-member",
        "/directory/readers/new" => "/become-a-member", "/membership/details" => "/account",
        "/membership/details/" => "/account", "/membership/update" => "/account/edit_profile" }.each do |old, page|
        get old
        assert_response :found, old
        assert_equal page, URI(response.location).path, old
      end
      sign_in
      get "/membership/details"
      follow_redirect!
      assert_select "#signals", /Welcome back/
    end

    test "the sign-in page's links to register go to the same form" do
      settings("reader.allow_registration?" => true)
      get "/account/login"
      links = css_select("a").select { _1.text.match?(/regist/i) }.map { URI(_1["href"]).path }.uniq
      assert_equal ["/become-a-member"], links
    end

    test "the registration form" do
      each_site do |site|
        get "/become-a-member"
        assert_response :ok
        assert_select "form[action='/become-a-member']", 1
        %w[forename surname phone mobile password password_confirmation post_line1 post_line2 post_city post_province
           postcode].each { |field| assert_select "form input[name='reader[#{field}]']", 1, field }
        assert_select "select[name='reader[post_country]']", 1
        assert_select "#newsletter_box_newsletter[checked]", 1, site
        assert_select "#newsletter_box_non_members[checked]", 1, site
        assert_select ".floatbox", site == :nzffa ? 1 : 0
        assert_select "label.required[for=reader_postcode]", site == :nzffa ? 1 : 0
        assert_match "we will send a confirmation email", response.body
      end
    end

    test "the printable form, where there is one" do
      { "/files/subscription-form.pdf" => 1, nil => 0 }.each do |path, count|
        settings("membership.subscription_form_path" => path)
        get "/become-a-member"
        assert_select "a[href='/files/subscription-form.pdf']", count
      end
    end

    test "the registration form with mistakes keeps what was typed and ticked" do
      # An address is needed only with a magazine (Dean, 24 December 2026).
      { stnz: :surname, nzffa: :postcode }.each do |site, missing|
        site == :stnz ? like_stnz : like_nzffa
        assert_no_difference(-> { RadiantReader::Reader.count }) { register({ missing => "" }, newsletter_boxes: ["", "newsletter"]) }
        assert_response :ok
        assert_select "p.has_error"
        assert_select "span.error-with-field > input#reader_#{missing}", 1
        assert_select "input[name='#{session[:email_field]}'][value='sam@example.nz']", 1
        assert_select "#newsletter_box_newsletter[checked]", 1
        assert_select "#newsletter_box_non_members[checked]", 0
        register({ post_line1: "", post_city: "", postcode: "" }, email: "#{site}@example.nz")
        assert_equal site == :stnz, response.redirect?, site
        reset!
      end
    end

    test "registering: the reader, their newsletters and the activation email, whatever the reader's own setting" do
      settings("reader.require_confirmation?" => false)
      register(newsletter_boxes: ["", "newsletter"])
      assert_redirected_to "#{ACCOUNT}/reader_activation"
      assert_equal "Thanks for registering with STNZ. Subscribed to newsletter.", flash[:notice]
      assert_equal [@newsletter.id], sam.group_ids
      refute sam.activated?
      assert_equal ["sam@example.nz"], ActionMailer::Base.deliveries.map(&:to).flatten
      assert sam.membership_id
      assert sam.clear_password.blank?
      follow_redirect!
      assert_match "Now please check your email", response.body
    end

    test "registering goes to the after-signup page when it's set, with every box ticked or none" do
      settings("membership.after_signup_path" => "/join/registered")
      register(newsletter_boxes: ["", "newsletter", "non_members"])
      assert_redirected_to "/join/registered"
      assert_equal [@newsletter.id, @non_members.id].sort, sam.group_ids.sort
      reset!
      register(email: "none@example.nz", newsletter_boxes: [""])
      assert_empty RadiantReader::Reader.find_by!(email: "none@example.nz").group_ids
    end

    test "only the form's own fields are saved" do
      register("special_cases" => "107", "membership_id" => "1", "activated_at" => "2020-01-01", "notes" => "x")
      assert_equal [nil, nil, nil], [sam.special_cases, sam.activated_at, sam.notes]
      refute_equal 1, sam.membership_id if @ann.membership_id
    end

    test "a filled-in trap field saves nothing" do
      register({ email: "bot@example.com" })
      assert_response :ok
      assert_nil RadiantReader::Reader.find_by(email: "sam@example.nz")
    end

    test "someone signed in goes to their account instead" do
      sign_in
      get "/become-a-member"
      assert_redirected_to ACCOUNT
      post "/become-a-member", params: { reader: { forename: "Sam" } }
      assert_redirected_to ACCOUNT
      assert_nil RadiantReader::Reader.find_by(forename: "Sam")
    end

    test "a secretary registers someone, activated, without the activation email, and stays signed in" do
      make_secretary
      sign_in
      ActionMailer::Base.deliveries.clear
      get "/become-a-member"
      assert_match "registers someone else", response.body
      assert_no_match "we will send a confirmation email", response.body
      register(newsletter_boxes: ["", "newsletter"])
      assert_redirected_to "/become-a-member"
      assert_equal "Registration of Sam Tane was successful.", flash[:notice]
      assert sam.activated?
      assert_equal [@newsletter.id], sam.group_ids
      assert_empty ActionMailer::Base.deliveries
      get "/account"
      assert_select ".contact_details dd", "ann@example.nz"
    end

    test "another extension can say where a secretary goes next" do
      make_secretary
      sign_in
      RadiantMembershipManager.next_for_secretary = ->(secretary) { "/next/#{secretary.id}" }
      register
      assert_redirected_to "/next/#{@ann.id}"
    ensure
      RadiantMembershipManager.next_for_secretary = nil
    end

    test "the account page: details, member number, subscription and invoices" do
      @ann.update!(membership_id: 4321, notes: "Office only")
      each_site do |site|
        { "true" => 1, "false" => 0 }.each do |shown, count|
          settings("membership.features.subscription_on_details?" => shown)
          reset!
          sign_in
          get "/account"
          assert_response :ok
          assert_select ".contact_details dt", Radiant::Config["membership.member_id_label"]
          assert_select ".contact_details dd", "4321"
          assert_select ".contact_details a[href$='/account/edit_profile']", "Update your contact details"
          assert_select ".subscription h3", { text: "Subscription", count: }, site
          assert_select ".subscription a[href='/subscriptions/new']", count
          assert_no_match "Office only", response.body
        end
      end
    end

    test "another extension can add to the account page" do
      region = Radiant::AdminUI.instance.account.dashboard.main
      paths = RadiantReader::AccountsController._view_paths
      RadiantReader::AccountsController.prepend_view_path(ActionView::FixtureResolver.new("another/_status.html.erb" => "<h2>Conference</h2>"))
      region << "another/status"
      sign_in
      get "/account"
      assert_equal ["Conference"], css_select("#body h2").map(&:text)
    ensure
      RadiantReader::AccountsController._view_paths = paths
      region.delete("another/status")
    end

    test "updating contact details, and the newsletter" do
      sign_in
      get "/account/edit_profile"
      assert_select "#newsletter_box_newsletter:not([checked])", 1
      assert_select "#newsletter_box_non_members", 0
      update({ forename: "Anne", post_city: "Taupo" }, newsletter_boxes: ["", "newsletter"])
      assert_redirected_to ACCOUNT
      @ann.reload
      assert_equal ["Anne", "Taupo", [@newsletter.id]], [@ann.forename, @ann.post_city, @ann.group_ids]
      update({ forename: "Anne" }, newsletter_boxes: [""])
      assert_empty @ann.reload.group_ids
    end

    test "details with a mistake change nothing, the newsletter included" do
      sign_in
      update({ surname: "" }, newsletter_boxes: ["", "newsletter"])
      assert_select "p.has_error"
      assert_select "#newsletter_box_newsletter[checked]", 1
      assert_empty @ann.reload.group_ids
    end

    test "changing the sign-in details needs the current password, and leaves the newsletter alone" do
      @ann.groups << @newsletter
      sign_in
      get "/account/preferences"
      assert_select "[id^=newsletter_box]", 0
      update({ email: "anne@example.nz" })
      assert_equal "ann@example.nz", @ann.reload.email
      update({ email: "anne@example.nz", current_password: "Pinewood7" })
      assert_equal ["anne@example.nz", [@newsletter.id]], [@ann.reload.email, @ann.group_ids]
    end

    test "a form posted to an old address saves nothing" do
      sign_in
      post "/membership/update", params: { reader: { pdnlb: "anne@example.nz", password: "Totara99", password_confirmation: "Totara99" } }
      assert_response :found
      assert_equal "ann@example.nz", @ann.reload.email
      assert @ann.valid_password?("Pinewood7")
    end

    test "the account and contact details pages need a reader" do
      %w[/account /account/edit_profile /account/preferences].each do |path|
        get path
        assert_redirected_to "#{ACCOUNT}/login", path
      end
    end

    test "asked for by script, the form comes without the layout" do
      get "/become-a-member", xhr: true
      assert_select "#page", 0
      assert_select "form[action='/become-a-member']", 1
      get "/become-a-member"
      assert_select "#page", 1
    end
  end
end
