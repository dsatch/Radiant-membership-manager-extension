require "rails/test_helper"
require_relative "../support/group_admin_pages"
require "minitest/mock"

module RadiantMembershipManager
  # Writing to a group: who it goes to, what it can contain, and that it
  # goes once.
  class GroupAdminMessagesTest < ActionDispatch::IntegrationTest
    include GroupAdminPages

    Message = RadiantReader::Message

    # Everyone gets newsletters, but Ann, the secretary.
    setup do
      [@bo, @noemail, @cy, @di].each { |reader| reader.groups << @newsletter }
      sign_in
    end

    def write(subject: "Field day", body: "Come along", group_admin_list: "index", **more)
      post at("/messages"), params: { message: { subject:, body:, group_admin_list:, **more } }
      Message.unscoped.where.not(group_admin_group_id: nil).order(:id).last
    end

    def send_it(message) = post(at("/messages/#{message.id}/deliver"))
    def sent_to(list)
      sent.clear
      send_it(write(group_admin_list: list))
      sent.flat_map(&:to).sort
    end

    def not_found
      yield
      assert_response :not_found
    end

    def html(mail = sent.last) = mail.body.decoded

    test "writing, previewing and sending to current members" do
      get at("/messages/new")
      assert_select "label[for=list_index]", "Current Members (2)"
      assert_select "label[for=list_past_members]", "Past Members - all (3)"
      assert_select "label[for=list_last_year_members]", "Past Members - last year only (2)"
      assert_select "p", /Only people who receive newsletters by email/
      assert_select "input#list_index[checked]"
      message = write
      assert_redirected_to at("/messages/#{message.id}")
      follow_redirect!
      assert_select "iframe[sandbox='allow-same-origin'][src='#{at("/messages/#{message.id}/preview")}']"
      assert_select "p", "Replies will go to you at ann@example.nz."
      assert_select "form[action='#{at("/messages/#{message.id}/deliver")}'] button", "Send to 2 people"
      get at("/messages/#{message.id}/preview")
      assert_select "p", "Come along"
      assert_empty sent

      send_it(message)
      follow_redirect!
      assert_select "#signals", /Your message was sent to 2 people/
      assert_equal %w[ann@example.nz bo@example.nz], sent.flat_map(&:to).sort
      assert_equal [1, 1], sent.map { _1.destinations.size }, "a separate email each"
      mail = sent.first
      assert_equal ["office@example.nz", "Ann Smith, Waikato"], [mail.from.first, mail[:from].display_names.first]
      assert_equal ["ann@example.nz"], mail.reply_to
      assert_equal "Field day", mail.subject
      assert_match "text/html", mail.content_type
      message.reload
      assert_equal [@ann.id, @bo.id].sort, message.recipients.ids.sort
      assert_equal [@waikato], message.groups.to_a
      assert_equal [[@waikato.id]], message.reader_message_deliveries.map(&:target_group_ids)
      assert message.published?
      get at("/messages")
      assert_select "#sent tbody tr", 1 do
        assert_select "td", /Current Members \(2\)/
        assert_select "td", "Ann Smith"
        assert_select "td", "15 June 2026"
      end
    end

    test "it's in the site's email layout, previewed with the author's own details" do
      Layout.create!(name: "email", content: "<h1>Dear <r:recipient:name /></h1><r:content />")
      message = write
      get at("/messages/#{message.id}/preview")
      assert_select "h1", "Dear Ann Smith"
      send_it(message)
      assert_equal ["Dear Ann Smith", "Dear Bo Grower"], sent.map { Nokogiri::HTML(html(_1)).at("h1").text }.sort
    end

    test "past members, whose message isn't listed as the group's" do
      { "last_year_members" => %w[cy@example.nz], "past_members" => %w[cy@example.nz di@example.nz] }.each do |list, addresses|
        sent.clear
        message = write(group_admin_list: list)
        send_it(message)
        assert_equal ["ann@example.nz", *addresses], sent.flat_map(&:to).sort, "and the group admin"
        refute message.reload.published?
        assert_equal [[]], message.reader_message_deliveries.map(&:target_group_ids)
      end
    end

    test "those who don't get newsletters are left out, but not the group admins" do
      set_field(@home_page, "group_admin_access_reader_ids", "#{@eve.id}, #{@noemail.id}")
      zoe = person("Zoe", [@waikato])
      @cy.groups.delete(@newsletter)
      assert_equal %w[ann@example.nz bo@example.nz eve@example.nz], sent_to("index"), "Eve is a group admin outside the group"
      assert_equal %w[ann@example.nz di@example.nz eve@example.nz], sent_to("past_members")
      assert_empty sent_to("last_year_members"), "not to the group admins alone"
      @bo.groups.delete(@newsletter)
      assert_equal %w[ann@example.nz eve@example.nz], sent_to("index"), "Ann is on this list, so it can go"
      settings("membership.newsletter_group_id" => "")
      get at("/messages/new")
      assert_select "p", text: /Only people who receive newsletters/, count: 0
      assert_equal %W[ann@example.nz bo@example.nz eve@example.nz #{zoe.email}], sent_to("index")
      assert_equal %w[ann@example.nz cy@example.nz eve@example.nz], sent_to("last_year_members")
    end

    test "it goes once" do
      message = write
      send_it(message)
      assert_no_difference(-> { sent.size }) { send_it(message) }
      follow_redirect!
      assert_select "#signals", /already been sent/
      assert_select "form[action$=deliver]", 0
      [[:patch, "", { message: { body: "Changed" } }], [:delete, "", {}], [:get, "/edit", {}]].each do |verb, path, params|
        public_send(verb, at("/messages/#{message.id}#{path}"), params:)
        assert_redirected_to at("/messages/#{message.id}")
      end
      assert_equal "Come along", message.reload.body
      other = write
      stale = Message.find(other.id)
      assert other.claim_sending!
      refute stale.claim_sending!
    end

    test "neither HTML nor Radius tags work in a message" do
      text = "Hi <r:recipient:name /> <r:find url='/'><r:title /></r:find>\n<script>alert(1)</script> &amp; <r:reader:password_reset_url />"
      message = write(body: text)
      expected = "<p>#{ERB::Util.html_escape(text).gsub("\n", "<br>\n")}</p>"
      get at("/messages/#{message.id}/preview")
      assert_includes response.body, expected
      send_it(message)
      assert_includes html, expected
      # What a member sees on their own page, and an administrator on theirs.
      reset!
      sign_in "bo@example.nz"
      get "/directory/messages/#{message.id}/preview"
      assert_includes response.body, expected
      reset!
      admin_sign_in
      get "/admin/readers/messages/#{message.id}/preview"
      assert_includes response.body, expected
      ["", "/#{message.id}"].each do |path|
        get "/admin/readers/messages#{path}"
        assert_response :success
      end
    end

    test "the subject is one line without markup" do
      message = write(subject: "Hi\r\nBcc: victim@example.nz")
      assert_equal "Hi Bcc: victim@example.nz", message.subject
      send_it(message)
      assert_equal [nil], sent.map(&:bcc).uniq
      assert_no_difference(-> { Message.count }) { write(subject: "<script>") }
      assert_response :unprocessable_entity
      assert_select "#errorExplanation li", "Message Subject can't contain < or >"
      assert_no_difference(-> { Message.count }) { write(subject: "", body: "") }
      assert_no_difference(-> { Message.count }) { write(group_admin_list: "everyone") }
    end

    def write_formatted(body) = post(at("/messages"), params: { formatted: "1", message: { subject: "Hi", body:, group_admin_list: "index" } })
    def newest = Message.unscoped.order(:id).last

    test "writing with the editor" do
      get at("/messages/new")
      assert_select "form textarea#message_body"
      assert_select "form [data-member-editor][data-textarea=message_body][data-flag=formatted][data-note=message_body_note]"
      assert_select "#message_body_note"
      assert_select "[data-html]", 0
      text = "<p>Hi <strong>all</strong></p><ul><li><a href=\"https://x.nz\">Map</a></li></ul>"
      write_formatted(text)
      assert_equal ["Formatted Text", text], [newest.filter_id, newest.body]
      get at("/messages/#{newest.id}/edit")
      assert_select "textarea", text: text
      assert_select "[data-html]", 0
      send_it(newest)
      assert_includes html, text
    end

    test "only what the editor's buttons make is kept" do
      escaped = "&lt;r:title /&gt;"
      write_formatted("<h1 onclick='x()'>Hi</h1><p><r:recipient:email />#{escaped}<img src=x onerror=x()>" \
                      "<a href='https://x.nz/<r:recipient:email />'>x</a><a href='javascript:x()'>y</a></p>")
      kept = "Hi<p>#{escaped}<a href=\"https://x.nz/%3Cr:recipient:email%20/%3E\">x</a><a>y</a></p>"
      assert_equal kept, newest.body, "cleaned when it's saved, so it's safe with any filter"
      newest.update_columns(body: "<p onclick='x()'><r:recipient:email />Later</p>")
      send_it(newest)
      assert_includes html, "<p>Later</p>", "and when it's sent"
      assert_no_difference(-> { Message.count }) { write_formatted("<p>&nbsp;</p>") }
      assert_select "#errorExplanation li", 1
    end

    test "a plain draft opens in the editor as HTML, and an edited one stays formatted" do
      draft = write(body: "A & <b>\n\nTwo")
      get at("/messages/#{draft.id}/edit")
      assert_select "textarea", text: "A & <b>\n\nTwo"
      assert_equal "<p>A &amp; &lt;b&gt;</p>\n\n<p>Two</p>", css_select("[data-member-editor]").first["data-html"]
      patch at("/messages/#{draft.id}"), params: { formatted: "1", message: { body: "<p>New</p>" } }
      assert_equal ["Formatted Text", "<p>New</p>"], [draft.reload.filter_id, draft.body]
      patch at("/messages/#{draft.id}"), params: { message: { body: "<p onclick='x()'>Newer</p>" } }
      assert_equal ["Formatted Text", "<p>Newer</p>"], [draft.reload.filter_id, draft.body]
    end

    test "without the CKEditor extension there's the text box alone" do
      GroupAdminMessage.stub(:editor?, false) do
        get at("/messages/new")
        assert_select "textarea#message_body"
        assert_select "[data-member-editor]", 0
        write_formatted("<b>Hi</b>")
        assert_equal ["Plain Text", "<p>&lt;b&gt;Hi&lt;/b&gt;</p>"], [newest.filter_id, newest.filtered_body]
      end
    end

    test "web addresses become links" do
      body = "See https://trees.example.com/a?b=1&c=2.\n\nOr (http://x.nz) javascript:alert(1) https://x.nz/\"onclick=1"
      send_it(write(body:))
      assert_includes html, '<p>See <a href="https://trees.example.com/a?b=1&amp;c=2">https://trees.example.com/a?b=1&amp;c=2</a>.</p>'
      links = Nokogiri::HTML.fragment(html).css("a").reject { _1.text == "Unsubscribe" }
      assert_equal ["https://trees.example.com/a?b=1&c=2", "http://x.nz", "https://x.nz/"], links.map { _1["href"] }
      assert_equal [["href"]], links.map { _1.attributes.keys }.uniq
    end

    test "the form can't choose the group, author, sender or status" do
      message = write(group_admin_group_id: @northland.id, group_admin_author_id: @bo.id, group_ids: [@northland.id], filter_id: "",
                      status_id: 100, sent_at: "2020-01-01", function_id: "password_reset", layout_id: 1)
      assert_equal [@waikato.id, @ann.id, [@waikato.id], "Plain Text", 1, nil, nil, nil],
                   [message.group_admin_group_id, message.group_admin_author_id, message.group_ids, message.filter_id, message.status_id,
                    message.sent_at, message.function_id, message.layout_id]
      patch at("/messages/#{message.id}"), params: { message: { group_admin_group_id: @northland.id, filter_id: "", body: "New" } }
      assert_equal [@waikato.id, "Plain Text", "New"], message.reload.then { [_1.group_admin_group_id, _1.filter_id, _1.body] }
    end

    test "drafts are their author's, and other groups' and the office's messages can't be reached" do
      set_field(@home_page, "group_admin_access_reader_ids", @bo.id)
      set_field(@south_page, "secretary_reader_id", @ann.id)
      draft = write
      done = write(subject: "Sent one")
      send_it(done)
      office = Message.create!(subject: "Office", body: "Secret", groups: [@waikato])
      [draft, office].each do |message|
        not_found { get "/group_admin/#{@northland.id}/messages/#{message.id}" }
      end
      not_found { get at("/messages/#{office.id}/preview") }
      reset!
      sign_in "bo@example.nz"
      get at("/messages")
      assert_select "#drafts", 0
      assert_select "#sent a", "Sent one"
      ["", "/preview", "/edit"].each { |path| not_found { get at("/messages/#{draft.id}#{path}") } }
      not_found { send_it(draft) }
      get at("/messages/#{done.id}/preview")
      assert_response :success
      assert_equal 2, sent.size
    end

    test "someone who is no longer a group admin can't send a draft" do
      draft = write
      set_field(@home_page, "secretary_reader_id", @bo.id)
      sent.clear
      send_it(draft)
      refused
      assert_empty sent
    end

    test "editing and deleting a draft" do
      draft = write
      get at("/messages/#{draft.id}/edit")
      assert_select "textarea", /Come along/
      patch at("/messages/#{draft.id}"), params: { message: { subject: "" } }
      assert_response :unprocessable_entity
      delete at("/messages/#{draft.id}")
      assert_redirected_to at("/messages")
      refute Message.exists?(draft.id)
    end

    test "failures" do
      RadiantReader::Reader.where(id: @cy.id).update_all(email: "1@trees.example.com")
      message = write(group_admin_list: "last_year_members")
      send_it(message)
      follow_redirect!
      assert_select "#signals", /Nobody on that list can be emailed/
      assert_nil message.reload.sent_at

      failing = ["bo@example.nz"]
      GroupAdminNotifier.before_deliver { |mail| raise "refused" if failing.include?(mail.message.to.first) }
      message = write
      send_it(message)
      follow_redirect!
      assert_select "#signals", /sent to 1 person.*couldn't be sent to 1 person: Bo Grower/m
      assert_equal [@ann.id], message.recipients.ids

      failing << "ann@example.nz"
      message = write
      send_it(message)
      follow_redirect!
      assert_select "#signals", /still a draft/
      assert_nil message.reload.sent_at
      refute message.published?
    ensure
      GroupAdminNotifier.reset_callbacks(:deliver)
    end

    test "without the office's name and address in the settings, the author's are used" do
      Radiant::Config.where(key: %w[email.name email.address]).delete_all
      Radiant::Config.initialize_cache
      send_it(write)
      assert_equal [["ann@example.nz"], ["ann@example.nz"]], [sent.last.from, sent.last.reply_to]
    end

    test "the office's own messages are as they were" do
      message = Message.create!(subject: "<b>Hi</b>", body: "<b>Hello <r:recipient:name /></b>")
      message.deliver([@bo])
      assert_equal ["<b>Hello Bo Grower</b>", ["office@example.nz"], "Members"],
                   [html, sent.last.reply_to, sent.last[:from].display_names.first]
    end
  end
end
