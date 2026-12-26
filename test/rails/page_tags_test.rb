require_relative "../support/group_admin_pages"

module RadiantMembershipManager
  class PageTagsTest < ActionDispatch::IntegrationTest
    include GroupAdminPages

    setup do
      @body = PagePart.create!(page: @home, name: "body", content: "")
      settings("membership.group_roles" => "secretary = 1\npresident = 2", "membership.website" => "https://www.example.org",
               "membership.members_group_id" => @waikato.root.id.to_s)
    end

    def show(text, page: @home) = page.reload.send(:parse, text)

    def on_site(text)
      @body.update!(content: text)
      get "/"
      assert_response :success
      response.body.strip
    end

    def email(text, reader: @bo)
      page = RadiantReader::MessagePage.new
      page.build_parts_from_hash!(body: text)
      page.mailer_vars = { :@reader => reader, :@host => "example.org" }
      page.render
    end

    test "greeting whoever is signed in, never from the cache" do
      assert_match %r{\A<a href='/account/login'>Login</a> or <a href='/account/register/'>Signup</a>\z}, on_site("<r:hello_or_login/>")
      assert_match(/private|no-cache|no-store/, response.headers["Cache-Control"])
      assert_equal "", on_site("<r:hello_or_blank/>")
      on_site("Nothing personal")
      assert_match(/public/, response.headers["Cache-Control"])
      sign_in
      assert_match(/\AHello Ann Smith\. .*Logout/, on_site("<r:hello_or_login/>"))
      assert_match(/\AHello Ann Smith\./, on_site("<r:hello_or_blank/>"))
      # Radiant's own users needn't have a name as readers.
      RadiantReader::Reader.find_by!(email: "ann@example.nz").update_columns(name: "", forename: "", surname: "")
      assert_match(/\AHello ann@example\.nz\./, on_site("<r:hello_or_blank/>"))
      assert_match(/private|no-cache|no-store/, response.headers["Cache-Control"])
    end

    test "what members see, and everyone else" do
      members = @waikato.root
      which = ->(attribute = "") { "<r:if_member#{attribute}>in</r:if_member><r:unless_member#{attribute}>out</r:unless_member>" }
      ann = RadiantReader::Reader.find_by!(email: "ann@example.nz")
      ann.groups.clear
      assert_equal "out", on_site(which[])
      assert_match(/private|no-cache|no-store/, response.headers["Cache-Control"], "not kept for the next visitor")
      sign_in
      assert_equal "out", on_site(which[]), "signed in, but not a member"
      ann.groups << @waikato
      assert_equal "out in in", on_site([which[], which[%( group="#{@waikato.id}")], which[%( group="#{@waikato.name}")]].join(" "))
      ann.groups << members
      assert_equal "in", on_site(which[])
      assert_equal "in", on_site(%(<r:group id="#{@waikato.id}">#{which[]}</r:group>)), "the same wherever it is"
      settings("membership.members_group_id" => "")
      assert_equal "out", on_site(which[]), "no members group, so no members"
      settings("membership.members_group_id" => members.id.to_s)

      other = RadiantReader::Group.create!(name: "Bakers, brewers")
      several = ->(*names) { on_site(which[%( group="#{names.join(", ")}")]) }
      assert_equal %w[in in out], [several[other.id, @waikato.id], several[@waikato.name, other.id], several[other.name]], "in any of them"
      ann.groups << other
      assert_equal "in", several[other.name], "a name with a comma in it"
      assert_raises(PageTags::TagError) { show(which[%( group="#{@waikato.id}, Nobody")]) }
      assert_raises(PageTags::TagError) { show(which[' group=""']) }
      assert_raises(PageTags::TagError) { show(which[' group="Nobody"']) }
      @bo.groups.clear
      assert_equal "out", email(which[])
      @bo.groups << members
      assert_equal "in", email(which[], reader: @bo.reload), "the recipient, not the sender"
    end

    test "a group's levy" do
      which = "<r:levy/>|<r:if_levy>pay</r:if_levy><r:unless_levy>free</r:unless_levy>"
      in_group = ->(group) { show(%(<r:group id="#{group.id}">#{which}</r:group>)) }
      assert_equal "NZD 25.00|pay", in_group[@waikato]
      assert_equal "NZD 25.00", show("<r:group:levy/>", page: @home_page), "its own home page"
      record = SubscriptionGroupRecord.find_by!(group_id: @waikato.id)
      settings("membership.currency" => "AUD")
      record.update!(annual_levy: 1250.5)
      assert_equal "AUD 1,250.50|pay", in_group[@waikato]
      record.update!(annual_levy: 0)
      assert_equal "AUD 0.00|free", in_group[@waikato]
      record.update!(annual_levy: 5, active: false)
      assert_equal "|free", in_group[@waikato], "members can't choose it"
      assert_equal "|free", in_group[@waikato.parent]
    end

    test "the membership levels, and what every member pays" do
      LevelRecord.find_by!(key: "41-plus").update!(active: false)
      LevelRecord.find_by!(key: "11-40").update!(name: "Big & tall", description: "Up to <40ha")
      LevelRecord.create!(key: "extra", name: "Optional", kind: "add_on", annual_price: 5, current_account_code: "4-1")
      list = ->(name) { show("<r:#{name}:each><r:name/> <r:price/>[<r:description/>];</r:#{name}:each>") }
      assert_equal "0 - 10ha NZD 61.00[];Big &amp; tall NZD 81.00[Up to &lt;40ha];", list["membership_levels"]
      assert_equal "Admin levy NZD 40.00[];", list["membership_charges"]
      assert_equal "Waikato: Admin levy", show(%(<r:group id="#{@waikato.id}"><r:name/>: <r:membership_charges><r:each><r:name/></r:each></r:membership_charges></r:group>))
    end

    test "the registration form" do
      assert_includes show("<r:register/>"), "load('/account/register')"
    end

    test "emailed links to the recipient's subscription pages" do
      token = @bo.perishable_token
      { "renewal" => "renew", "print_renewal" => "print_renewal", "print_receipt" => "print" }.each do |name, path|
        url = "https://www.example.org/subscriptions/#{path}?reader_id=#{@bo.id}&amp;token=#{token}"
        assert_equal url, email("<r:recipient:subscription_#{name}_url/>")
        assert_equal %(<a href="#{url}" class="b">Go</a>), email(%(<r:recipient:subscription_#{name}_link class="b">Go</r:recipient:subscription_#{name}_link>))
      end
      assert_match(/>renew your subscription</, email("<r:recipient:subscription_renewal_link/>"))
    end

    test "a link to the recipient's latest unpaid invoice, or nothing without one" do
      assert_equal "[]", email("[<r:recipient:subscription_invoice_link/>]")
      sub = Subscription.create!(reader: @bo, begins_on: Date.current, expires_on: Date.current.end_of_year)
      order = Order.new(subscription: sub)
      order.order_lines.build(kind: "level", particular: "Membership", amount: 50)
      order.save!
      link = email("<r:recipient:subscription_invoice_link/>")
      assert_match(%r{\A<a href="[^"]*/subscriptions/print\?id=#{sub.id}&amp;reader_id=#{@bo.id}&amp;token=[^"]+">your invoice</a>\z}, link)
      order.update!(paid_on: Date.current, payment_method: "Cheque")
      assert_equal "", email("<r:recipient:subscription_invoice_url/>")
    end

    test "a recipient with no token is given one" do
      @bo.update_columns(perishable_token: "")
      assert_match(/token=\S{10,}/, email("<r:recipient:subscription_renewal_url/>"))
      assert_predicate @bo.reload.perishable_token, :present?
    end

    test "officers, named by the group roles setting" do
      group = %(<r:group id="#{@waikato.id}">)
      assert_equal "Ann", show("#{group}<r:secretary:reader:forename/></r:group>")
      assert_equal "Ann", show("#{group}<r:secretary><r:reader:forename/></r:secretary></r:group>")
      assert_equal "", show("#{group}<r:president:reader:forename/></r:group>")
      set_field(@home_page, "president_reader_id", @bo.id)
      assert_equal "Bo", show("#{group}<r:president:reader:forename/></r:group>")
      set_field(@home_page, "president_reader_id", 999_999)
      assert_equal "", show("#{group}<r:president:reader:forename/></r:group>")
      assert_raises(PageTags::TagError) { show("<r:secretary>x</r:secretary>") }
      settings("membership.group_roles" => "treasurer = 3")
      assert_not_includes Page.new.tags, "secretary"
      assert_includes Page.new.tags, "treasurer:reader"

      settings("membership.group_roles" => "secretary = 1\r\npresident\r\n  treasurer")
      set_field(@home_page, "president_reader_id", @bo.id)
      assert_equal "Bo", show("#{group}<r:president:reader:forename/></r:group>", page: Page.find(@home.id)), "a role with no reader group"
      assert_equal "", show("#{group}<r:treasurer:reader:forename/></r:group>", page: Page.find(@home.id))
    end

    test "lists of groups, named by the group lists setting" do
      assert_not_includes Page.new.tags, "branches"
      holder = @waikato.parent
      settings("membership.group_lists" => "branches = #{holder.id}\ntitles = #{holder.id}")
      names = holder.children.map(&:name).sort
      assert_operator names.size, :>, 1
      assert_equal names.join(","), show("<r:branches:each:group><r:name/>,</r:branches:each:group>").chomp(",")
      assert_equal names.reverse.join(","), show(%(<r:branches><r:each order="desc"><r:group:name/>,</r:each></r:branches>)).chomp(",")
      assert_equal "Ann", show(%(<r:branches:each:group><r:secretary:reader:forename/></r:branches:each:group>))
      assert_equal @waikato.name, show(%(<r:branch id="#{@waikato.id}"><r:group:name/></r:branch>))
      assert_equal "", show(%(<r:branch id="999999"><r:group:name/></r:branch>))
      assert_equal "Home", show("<r:title/>"), "a name already taken keeps its meaning"
      assert_raises(RadiantReader::Tags::TagError) { show(%(<r:branches:each by="nonsense">x</r:branches:each>)) }
    end

    test "the manual's examples of these tags" do
      settings("membership.group_lists" => "branches = #{@waikato.parent.id}")
      lists, officers = Engine.root.join("docs/manual.md").read.scan(/```html\n(.*?)```/m).flatten
      shown = show(officers.sub('id="12"', %(id="#{@waikato.id}")))
      assert_includes shown, "<p>Secretary: Ann Smith</p>"
      assert_not_includes shown, "President"
      shown = show(lists)
      assert_includes shown, "<li>#{@waikato.name}: Ann Smith</li>"
      assert_equal @waikato.parent.children.where(friends: false).count, shown.scan("<li>").size
    end

    test "a link to a group's group admin page" do
      link = ->(group, inner = "<r:admin_link/>") { show(%(<r:group id="#{group.id}">#{inner}</r:group>)) }
      assert_equal %(<a href="/group_admin/#{@waikato.id}">/group_admin/#{@waikato.id}</a>), link.(@waikato)
      assert_equal %(<a href="/group_admin/#{@waikato.id}" class="a">Admin</a>), link.(@waikato, %(<r:admin_link class="a">Admin</r:admin_link>))
      assert_equal "", link.(@waikato.parent)
      @waikato.update!(homepage: nil)
      assert_equal "", link.(@waikato)
    end
  end
end
