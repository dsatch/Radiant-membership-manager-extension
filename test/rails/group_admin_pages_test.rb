require "rails/test_helper"
require_relative "../support/group_admin_pages"

module RadiantMembershipManager
  # A group's pages for its secretary: who gets in, the lists, the email
  # addresses, the downloads and editing a member. (The lists' rules are
  # compared with the old pages in group_admin_test.rb.)
  class GroupAdminPagesTest < ActionDispatch::IntegrationTest
    include GroupAdminPages

    PAGES = ["", "/past_members", "/last_year_members", "/email", "/email_past_members", "/email_last_year_members", ".csv", ".xls",
             "/messages", "/messages/new"].freeze

    def names = css_select("tbody tr td:nth-child(2)").map(&:text)

    test "every page needs a group admin of that group" do
      PAGES.each do |path|
        get at(path)
        assert_redirected_to %r{/account/login}, path
      end
      sign_in "bo@example.nz"
      (PAGES + ["/edit/#{@bo.membership_id}"]).each do |path|
        get at(path)
        refute_match(/ann@example.nz|cy@example.nz/, response.body, path)
        refute_equal "application/vnd.ms-excel", response.media_type
      end
      get at
      refused
      post at("/update/#{@ann.membership_id}"), params: { reader: { surname: "Taken" } }
      assert_equal "Smith", @ann.reload.surname
    end

    test "group admins come from the group's own home page" do
      sign_in
      get at
      assert_response :success
      get "/group_admin/#{@northland.id}"
      refused
      @northland.update!(homepage: nil)
      PageField.create!(page_id: nil, name: "secretary_reader_id", content: @ann.id.to_s) # left from a deleted page
      get "/group_admin/#{@northland.id}"
      refused
      set_field(@home_page, "secretary_reader_id", "")
      get at
      refused
      set_field(@home_page, "group_admin_access_reader_ids", "#{@bo.id}, #{@ann.id}")
      get at
      assert_response :success
    end

    test "the lists" do
      sign_in
      get at
      assert_equal ["Bo Grower", "Una Grower", "Ann Smith"], names
      assert_select "h2", "Waikato Current Members"
      assert_select "th", "Nzffa Membership"
      get at("/past_members")
      assert_equal ["Cy Grower", "Di Grower"], names.sort
      get at("/last_year_members")
      assert_equal ["Cy Grower"], names
      assert_select "a[href='#{at("/last_year_members.csv")}']"
    end

    test "the addresses to paste, without placeholders, and safely shown" do
      @bo.update_columns(forename: "<b>Bo</b>")
      [@bo, @noemail, @cy].each { |reader| reader.groups << @newsletter }
      sign_in
      get at("/email")
      assert_match '&quot;Ann Smith&quot; &lt;ann@example.nz&gt;', response.body
      assert_match "&lt;b&gt;Bo&lt;/b&gt;", response.body
      refute_match "1234@", response.body
      get at("/email_last_year_members")
      assert_select "#addresses", '"Cy Grower" <cy@example.nz>'
    end

    test "those who don't get newsletters aren't in the addresses, but are in the downloads" do
      sign_in
      get at("/email")
      assert_select "#addresses", '"Ann Smith" <ann@example.nz>', "the group admin always is"
      assert_select "p", /People who don't receive newsletters/
      get at("/email_past_members")
      assert_select "#addresses", 0
      assert_select "p", "Nobody on this list can be emailed."
      get at(".csv")
      assert_includes response.body, "bo@example.nz"
      get at("/past_members.csv")
      assert_includes response.body, "cy@example.nz"
      settings("membership.newsletter_group_id" => "")
      get at("/email_past_members")
      assert_select "#addresses", /cy@example.nz.*di@example.nz|di@example.nz.*cy@example.nz/
      assert_select "p", text: /People who don't receive newsletters/, count: 0
    end

    test "the downloads" do
      sign_in
      get at(".csv")
      rows = CSV.parse(response.body)
      assert_equal %w[nzffa_membership_id name email phone postal_address], rows.first
      assert_equal [@ann.membership_id.to_s, "Ann Smith", "ann@example.nz", "07 123 4567", "1 Tree Road\nRotorua 3010"], rows.last
      assert_match(/filename="waikato_index_.*\.csv"/, response.headers["Content-Disposition"])
      get at("/last_year_members.xls")
      sheet = Spreadsheet.open(StringIO.new(response.body)).worksheet(0)
      assert_equal ["Waikato downloaded 2026-06-15"], sheet.row(0).to_a
      assert_equal ["Cy Grower", "cy@example.nz"], sheet.row(2).to_a[1, 2]
    end

    test "a member's details can be changed, only those on the form" do
      sign_in
      get at("/edit/#{@cy.membership_id}")
      assert_select "input[name='reader[surname]'][value=Grower]"
      post at("/update/#{@cy.membership_id}"),
           params: { reader: { surname: "Tane", notes: "Rang", email: "evil@example.nz", special_cases: "107", membership_id: "1", group_ids: [@secretaries.id],
                               password: "Changed99", password_confirmation: "Changed99" } }
      assert_redirected_to at
      follow_redirect!
      assert_select "#signals", /Updated member/
      @cy.reload
      assert_equal ["Tane", "Rang", "cy@example.nz", nil, []], [@cy.surname, @cy.notes, @cy.email, @cy.special_cases, @cy.group_ids]
      assert @cy.valid_password?("Pinewood7")
    end

    test "a mistake is shown, but not one that was there already" do
      @bo.update_columns(postcode: nil)
      sign_in
      post at("/update/#{@bo.membership_id}"), params: { reader: { surname: "", mobile: "021 1" } }
      assert_response :unprocessable_entity
      assert_select "#errorExplanation li", 1
      assert_select "input[name='reader[mobile]'][value='021 1']"
      assert_nil @bo.reload.mobile
      post at("/update/#{@bo.membership_id}"), params: { reader: { mobile: "021 1" } }
      assert_redirected_to at
      assert_equal "021 1", @bo.reload.mobile
    end

    test "someone who isn't on the group's lists can't be opened or changed" do
      sign_in
      get at("/edit/#{@eve.membership_id}")
      refused
      post at("/update/#{@eve.membership_id}"), params: { reader: { surname: "Taken" } }
      assert_equal "Grower", @eve.reload.surname
    end

    test "a member's email address is shown, not changed" do
      sign_in
      get at("/edit/#{@bo.membership_id}")
      assert_select "#email", /bo@example.nz\s+Members change their own/
      assert_select "input[name='reader[email]']", 0
    end

    test "the newsletter box" do
      sign_in
      get at("/edit/#{@bo.membership_id}")
      assert_select "#newsletter_box_newsletter:not([checked])"
      assert_select "#newsletter_box_non_members", 0
      post at("/update/#{@bo.membership_id}"), params: { reader: {}, newsletter_boxes: ["newsletter"] }
      assert_equal [@waikato.id, @newsletter.id].sort, @bo.reload.group_ids.sort
      post at("/update/#{@bo.membership_id}"), params: { reader: { mobile: "" } }
      assert_equal [@waikato.id], @bo.reload.group_ids
    end

    test "the roles" do
      presidents = group("Presidents")
      settings("membership.group_roles" => "secretary = #{@secretaries.id}\npresident = #{presidents.id}")
      set_field(@home_page, "president_reader_id", @cy.id)
      set_field(@south_page, "president_reader_id", @cy.id)
      @cy.update!(group_ids: [presidents.id])
      sign_in
      get at("/edit/#{@ann.membership_id}")
      assert_select "#role_secretary[checked][disabled]"
      get at("/edit/#{@bo.membership_id}")
      assert_select "#role_president:not([checked])"

      post at("/update/#{@bo.membership_id}"), params: { reader: {}, roles: ["president"] }
      assert_equal @bo.id.to_s, field(@home_page, "president_reader_id")
      assert_includes @bo.reload.group_ids, presidents.id
      assert_includes @cy.reload.group_ids, presidents.id, "still Northland's president"

      set_field(@south_page, "president_reader_id", "")
      post at("/update/#{@bo.membership_id}"), params: { reader: { mobile: "1" } }
      assert field(@home_page, "president_reader_id").blank?
      refute_includes @bo.reload.group_ids, presidents.id

      post at("/update/#{@bo.membership_id}"), params: { reader: {}, roles: ["secretary"] }
      assert_equal @bo.id.to_s, field(@home_page, "secretary_reader_id")
      assert_redirected_to @home_page.path
      follow_redirect!
      assert_response :success
      get at
      refused
    end

    test "a secretary who hands on the role" do
      settings("membership.group_roles" => "secretary = #{@secretaries.id}")
      sign_in
      set_field(@home_page, "group_admin_access_reader_ids", @ann.id)
      post at("/update/#{@bo.membership_id}"), params: { reader: {}, roles: ["secretary"] }
      assert_redirected_to at, "still a group admin"

      set_field(@home_page, "secretary_reader_id", @ann.id)
      set_field(@home_page, "group_admin_access_reader_ids", "")
      @home_page.update!(status_id: Status[:draft].id)
      post at("/update/#{@bo.membership_id}"), params: { reader: {}, roles: ["secretary"] }
      assert_redirected_to "/account", "the home page is a draft"
    end

    test "the secretary names the other group admins, who can't" do
      settings("membership.group_roles" => "secretary = #{@secretaries.id}\npresident")
      sign_in
      get at("/edit/#{@bo.membership_id}")
      assert_select "#role_group_admin:not([checked]):not([disabled])"
      post at("/update/#{@bo.membership_id}"), params: { reader: {}, roles: ["group_admin"] }
      assert_equal @bo.id.to_s, field(@home_page, "group_admin_access_reader_ids")
      post at("/update/#{@cy.membership_id}"), params: { reader: {}, roles: ["group_admin"] }
      assert_equal @bo.id.to_s, field(@home_page, "group_admin_access_reader_ids"), "not a past member"

      reset!
      sign_in "bo@example.nz"
      get at("/edit/#{@bo.membership_id}")
      assert_select "#role_group_admin[checked][disabled]"
      assert_select "#role_secretary[disabled]:not([checked])"
      assert_select "#role_president:not([disabled])"
      post at("/update/#{@bo.membership_id}"), params: { reader: {}, roles: %w[secretary president] }
      post at("/update/#{@noemail.membership_id}"), params: { reader: {}, roles: ["group_admin"] }
      assert_equal @ann.id.to_s, field(@home_page, "secretary_reader_id")
      assert_equal @bo.id.to_s, field(@home_page, "president_reader_id")
      assert_equal @bo.id.to_s, field(@home_page, "group_admin_access_reader_ids")

      reset!
      sign_in
      get at("/edit/#{@ann.membership_id}")
      assert_select "p", /tick this to stay one after handing on/
      post at("/update/#{@bo.membership_id}"), params: { reader: {}, roles: ["president"] }
      assert field(@home_page, "group_admin_access_reader_ids").blank?
      reset!
      sign_in "bo@example.nz"
      get at
      refused
    end

    test "only current members are given roles" do
      settings("membership.group_roles" => "secretary = #{@secretaries.id}\npresident")
      sign_in
      get at("/edit/#{@cy.membership_id}")
      assert_response :success
      assert_select "input[name='roles[]']", 0
      post at("/update/#{@cy.membership_id}"), params: { reader: { mobile: "1" }, roles: %w[secretary president] }
      assert_equal "1", @cy.reload.mobile
      assert_equal @ann.id.to_s, field(@home_page, "secretary_reader_id")
      assert_nil field(@home_page, "president_reader_id")
      refute_includes @cy.group_ids, @secretaries.id

      set_field(@home_page, "president_reader_id", @cy.id)
      get at("/edit/#{@cy.membership_id}")
      assert_select "input[name='roles[]']", 1
      post at("/update/#{@cy.membership_id}"), params: { reader: { mobile: "1" } }
      assert field(@home_page, "president_reader_id").blank?
    end

    # A page form's fields, as Radiant's form sends them.
    def fields_form(*fields) = { page: { title: "Waikato branch", fields_attributes: fields.each_with_index.to_h { |f, i| [i.to_s, f] } } }

    # Someone who may edit the page: a designer, or a group admin with a
    # login limited to their group's pages (the page permissions extension).
    def page_editor(kind)
      admin_user(kind, admin: false).tap do |user|
        next user.update!(designer: true) if kind == "designer"

        @bo.update!(user_id: user.id)
        @home_page.update!(group_id: @waikato.id)
      end
    end

    %w[designer limited].each do |kind| test "a #{kind} user can't change the fields that say who a group's group admins are" do
      secretary = PageField.find_by(page_id: @home_page.id, name: "secretary_reader_id")
      other = PageField.create!(page_id: @home_page.id, name: "president_reader_id", content: "1")
      address = "/admin/pages/#{@home_page.id}"
      page_editor(kind)
      admin_sign_in(kind)
      get "#{address}/edit"
      assert_select ".access_fields_note", /Only an administrator/

      put address, params: fields_form({ id: secretary.id, name: secretary.name, content: @ann.id }, { id: other.id, name: other.name, content: "2" })
      assert_equal "Waikato branch", @home_page.reload.title
      assert_equal "2", other.reload.content, "other fields are saved"
      assert_nil flash[:error], "nothing was kept out that had changed"

      [{ id: secretary.id, name: secretary.name, content: @bo.id }, { id: secretary.id, name: "other", content: @bo.id },
       { id: secretary.id, name: secretary.name, _destroy: "true" }, { id: other.id, name: "secretary_reader_id", content: @bo.id },
       { name: "group_admin_access_reader_ids", content: @bo.id }, { name: "Group_Admin_Access_Reader_IDs ", content: @bo.id },
       { name: "secr\u00e9tary_reader_id", content: @bo.id }].each do |posted|
        put address, params: fields_form(posted)
        assert_match(/only an administrator/, flash[:error], posted.inspect)
        assert_equal [["president_reader_id", "2"], ["secretary_reader_id", @ann.id.to_s]],
                     PageField.where(page_id: @home_page.id).pluck(:name, :content).sort, posted.inspect
      end
      put address, params: { page: { fields_attributes: [{ name: "group_admin_access_reader_ids", content: @bo.id }, { name: "motto", content: "Grow" }] } }, as: :json
      assert_nil field(@home_page, "group_admin_access_reader_ids")
      assert_equal "Grow", field(@home_page, "motto")
      put "/admin/pages/#{@south_page.id}", params: { page: { title: "South", field_ids: [secretary.id] } }
      assert_equal @home_page.id, secretary.reload.page_id
      post "/admin/pages/#{@home_page.id}/children", params: { page: { title: "New", slug: "new", breadcrumb: "New", parent_id: @home_page.id,
                                                                  fields_attributes: { "0" => { name: "secretary_reader_id", content: @bo.id } } } }
      assert_nil field(Page.find_by!(slug: "new"), "secretary_reader_id")

      post "/admin/page_fields", params: { page_field: { name: "secretary_reader_id" }, page_field_counter: 3 }
      assert_response :forbidden
      assert_select "input", 0
      assert_select "p", /Only an administrator/
      post "/admin/page_fields", params: { page_field: { name: "motto" }, page_field_counter: 3 }
      assert_response :success
      patch "/admin/page_fields/#{secretary.id}", params: { page_field: { content: @bo.id } }
      delete "/admin/page_fields/#{secretary.id}"
      patch "/admin/page_fields/#{other.id}", params: { page_field: { name: "secretary_reader_id" } }
      assert_equal [@ann.id.to_s, "president_reader_id"], [secretary.reload.content, other.reload.name]
    end end

    test "an administrator changes and adds them" do
      secretary = PageField.find_by(page_id: @home_page.id, name: "secretary_reader_id")
      admin_sign_in
      get "/admin/pages/#{@home_page.id}/edit"
      assert_select ".access_fields_note", 0
      post "/admin/page_fields", params: { page_field: { name: "group_admin_access_reader_ids" }, page_field_counter: 3 }
      assert_response :success
      put "/admin/pages/#{@home_page.id}", params: fields_form({ id: secretary.id, name: secretary.name, content: @bo.id },
                                                                 { name: "group_admin_access_reader_ids", content: @ann.id })
      assert_equal [@bo.id.to_s, @ann.id.to_s], [secretary.reload.content, field(@home_page, "group_admin_access_reader_ids")]
    end

    test "the account page lists the groups someone administers" do
      sign_in
      get "/account"
      assert_select "#administered_groups li", 1
      assert_select "#administered_groups a[href='#{at}']"
      assert_select "#administered_groups a[href='#{at("/messages")}']"
      reset!
      sign_in "bo@example.nz"
      get "/account"
      assert_select "#administered_groups", 0
    end

    test "the old branch_admin addresses go to the group admin pages" do
      { "" => "", "/" => "", "/past_members.csv" => "/past_members.csv", "/messages/3" => "/messages/3", "/email?a=1" => "/email?a=1" }.each do |old, new|
        get "/branch_admin/#{@waikato.id}#{old}"
        assert_redirected_to "/group_admin/#{@waikato.id}#{new}"
      end
      get "/branch_admin/x"
      assert_response :not_found
    end
  end
end
