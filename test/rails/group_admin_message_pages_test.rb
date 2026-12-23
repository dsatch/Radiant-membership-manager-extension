require "rails/test_helper"
require_relative "../support/group_admin_pages"

module RadiantMembershipManager
  # Including one of the group's pages in a group message.
  class GroupAdminMessagePagesTest < ActionDispatch::IntegrationTest
    include GroupAdminPages

    Message = RadiantReader::Message

    setup do
      [@bo, @cy, @di].each { |reader| reader.groups << @newsletter }
      settings("membership.website" => "https://www.trees.example.nz")
      @news = add_page("Autumn news", body: "<p>Rain at last.</p>")
      sign_in
    end

    def add_page(title, parent: @home_page, body: "Text", groups: [], **attributes)
      Page.create!(title:, slug: title.parameterize, breadcrumb: title, status_id: 100, parent:, **attributes).tap do |page|
        page.parts.create!(name: "body", content: body)
        page.update!(group_ids: groups.map(&:id)) if groups.any?
      end
    end

    def write(page: @news, body: "Come along", group_admin_list: "index")
      post at("/messages"), params: { message: { subject: "News", body:, group_admin_list:, group_admin_page_id: page&.id } }
      Message.unscoped.where.not(group_admin_group_id: nil).order(:id).last
    end

    def send_it(message) = post(at("/messages/#{message.id}/deliver"))
    def html(mail = sent.last) = mail.body.decoded
    def offered = IncludedPage.offered(@waikato).map(&:title)

    test "a page goes after the message, with a link to it" do
      get at("/messages/new")
      assert_select "select[name='message[group_admin_page_id]'] option", "Autumn news (/waikato/autumn-news/)"
      message = write
      get at("/messages/#{message.id}/preview")
      assert_match(%r{<p>Come along</p>\n<hr>\n<h2>Autumn news</h2>\n<p>Rain at last.</p>\n<p><a href="https://www.trees.example.nz/waikato/autumn-news/">Read this on the website</a></p>}, response.body)
      send_it(message)
      assert_equal 2, sent.size
      sent.each { assert_includes html(_1), "<p>Rain at last.</p>" }
    end

    test "the message can be the page alone, but not nothing" do
      message = write(body: "")
      send_it(message)
      assert html.start_with?("<h2>Autumn news</h2>")
      assert_no_difference(-> { Message.count }) { write(page: nil, body: "") }
      assert_select "#errorExplanation"
    end

    test "past members can be sent one" do
      send_it(write(group_admin_list: "past_members"))
      assert_equal %w[ann@example.nz cy@example.nz di@example.nz], sent.flat_map(&:to).sort
      sent.each { assert_includes html(_1), "Rain at last." }
    end

    test "only the group's published pages, that its members can see, newest first" do
      members = RadiantReader::Group.create!(name: "Everyone")
      settings("membership.members_group_id" => members.id)
      Page.update_all(published_at: 9.days.ago)
      below = add_page("Below", parent: @news, published_at: 4.days.ago, groups: [members])
      add_page("Ours", groups: [@waikato], published_at: 3.days.ago)
      add_page("Draft", status_id: 1)
      hidden = add_page("Committee", groups: [@northland])
      add_page("Below committee", parent: hidden)
      add_page("Another branch's", parent: @south_page)
      assert_equal ["Ours", "Below", "Autumn news", "Waikato"], offered
      owned = add_page("Owned", parent: @home, published_at: 2.days.ago)
      owned.update!(owning_group: @waikato)
      add_page("Below owned", parent: owned, published_at: 1.day.ago)
      assert_equal ["Below owned", "Owned"], offered.first(2)
      below.update!(group_ids: [members.id, @northland.id])
      assert_includes offered, "Below", "either group will do"
    end

    test "another page can't be chosen by its id" do
      secret = add_page("Secret", parent: @south_page, body: "Private")
      assert_no_difference(-> { Message.count }) { write(page: secret) }
      assert_response :unprocessable_entity
      assert_select "#errorExplanation", /can't be used now/
      message = write
      patch at("/messages/#{message.id}"), params: { message: { group_admin_page_id: secret.id } }
      assert_equal @news.id, message.reload.group_admin_page_id
      message.update_columns(group_admin_page_id: secret.id)
      get at("/messages/#{message.id}/preview")
      refute_includes response.body, "Private"
      send_it(message)
      assert_empty sent
    end

    test "a page that's no longer published stops the message" do
      message = write
      @news.update!(status_id: 1)
      get at("/messages/#{message.id}")
      assert_select "#page_unavailable"
      assert_select "#send", 0
      send_it(message)
      follow_redirect!
      assert_select "#signals", /can't be used now/
      assert_empty sent
      assert_nil message.reload.sent_at
      patch at("/messages/#{message.id}"), params: { message: { group_admin_page_id: "" } }
      send_it(message)
      assert_equal 2, sent.size
    end

    test "a draft follows the page, and a sent message keeps it" do
      message = write
      @news.part("body").update!(content: "<p>Changed.</p>")
      send_it(message)
      assert_includes html, "Changed."
      @news.part("body").update!(content: "<p>Later.</p>")
      get at("/messages/#{message.id}/preview")
      assert_includes response.body, "Changed."
      @news.destroy
      get at("/messages/#{message.id}")
      assert_select "#page_unavailable", 0
      get at("/messages/#{message.id}/preview")
      assert_includes response.body, "Changed."
    end

    test "if nobody could be sent it, it's a draft again and follows the page" do
      GroupAdminNotifier.before_deliver { raise "refused" }
      message = write
      send_it(message)
      @news.part("body").update!(content: "<p>Changed.</p>")
      assert_includes message.reload.filtered_body, "Changed."
    ensure
      GroupAdminNotifier.reset_callbacks(:deliver)
    end

    test "the page's tags work, as for a visitor, and once only" do
      @news.part("body").update!(content: "<r:title /> <r:if_reader>Hello <r:reader:name /></r:if_reader><r:unless_reader>Visitor</r:unless_reader>")
      message = write
      get at("/messages/#{message.id}/preview")
      assert_match(/<\/h2>\s*Autumn news\s+Visitor/, response.body, "though Ann is signed in")
      refute_includes response.body, "Hello"
      # Tags left as text, or in the page's title, aren't run by the email.
      typed = "&lt;r:recipient:email /&gt;<b title=\"&lt;r:recipient:email /&gt;\">x</b>"
      @news.part("body").update!(content: typed)
      @news.update!(title: "<r:recipient:email />")
      send_it(message)
      sent.each { |mail| refute_includes html(mail), mail.to.first }
      assert_equal 3, html.scan("&lt;r:recipient:email /").size
    end

    # Such as from a tag that shows something typed elsewhere.
    test "a Radius tag left in the drawn page is shown, not run" do
      drawn = "<r:recipient:email /><style>a { content: '<r:recipient:email />' }</style>"
      page = Struct.new(:id, :title, :path) { define_method(:render_part) { |_| drawn } }.new(1, "News", "/news/")
      html = IncludedPage.html(page, website: "https://t.nz", link_text: "Read")
      assert_equal 2, html.scan("&lt;r:recipient:email").size
      refute_match(%r{</?r:}i, html)
    end

    test "a page that fails isn't sent" do
      @news.part("body").update!(content: "<r:nonsense />")
      message = write
      send_it(message)
      assert_empty sent
      assert_nil message.reload.sent_at
    end

    test "links and images get the website's address, and what emails can't run is left out" do
      body = <<~HTML
        <a href="/join">a</a><a href="more">b</a><a href="#top">c</a><a href="mailto:a@b.nz">d</a><a href="http://x.nz/y">e</a><a href="//y.nz/z">f</a>
        <img src="/system/assets/1/normal/a photo_normal.jpg" srcset="/a.jpg 1x, /b.jpg 2x"><script>x()</script><iframe src="/v"></iframe>
      HTML
      result = Nokogiri::HTML5.fragment(IncludedPage.absolute(body, "https://t.nz/news/autumn/"))
      assert_equal ["https://t.nz/join", "https://t.nz/news/autumn/more", "https://t.nz/news/autumn/#top", "mailto:a@b.nz", "http://x.nz/y", "https://y.nz/z"],
                   result.css("a").map { _1["href"] }
      assert_equal ["https://t.nz/system/assets/1/normal/a%20photo_normal.jpg", "https://t.nz/a.jpg 1x, https://t.nz/b.jpg 2x"],
                   %w[src srcset].map { result.at("img")[_1] }
      assert_empty result.css("script, iframe")
    end

    test "the title is text" do
      @news.update!(title: "Trees & <b>us</b>")
      assert_includes write.filtered_body, "<h2>Trees &amp; &lt;b&gt;us&lt;/b&gt;</h2>"
    end

    test "opening a plain draft in the editor leaves the page out of the text" do
      message = write
      get at("/messages/#{message.id}/edit")
      assert_equal "<p>Come along</p>", css_select("[data-member-editor]").first["data-html"]
      assert_select "option[selected][value='#{@news.id}']"
    end

    test "with no pages there's nothing to choose" do
      Page.where(id: [@news.id, @home_page.id]).update_all(status_id: 1)
      get at("/messages/new")
      assert_select "select", 0
    end
  end
end
