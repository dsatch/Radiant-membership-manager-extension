require "rails/test_helper"
require_relative "../support/admin_pages"

module RadiantMembershipManager
  # The guided setup's groups: their kinds, home pages, levies, friends and
  # officers.
  class AdminSetupGuideGroupsTest < ActionDispatch::IntegrationTest
    include AdminPages

    PATH = "/admin/readers/setup/guide".freeze

    setup do
      admin_sign_in
      @home = Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: 100)
    end
    teardown { Radiant::Config["reader.allow_registration?"] = "true" }

    def answer(question, go: "next", **params) = put("#{PATH}/#{question}", params: { go:, **params })
    def setting(key) = Radiant::Config["membership.#{key}"]
    def group(name) = RadiantReader::Group.find_by!(name:)
    def rows(*all) = all.each_with_index.to_h { |row, i| [i.to_s, row] }
    def names(*all) = rows(*all.map { { name: _1 } })
    def page(path) = Page.find_by_path(path, false)

    def begin_with(charge: "website")
      answer "organisation", name: "Example Growers"
      answer "contact", website: "https://growers.example.org", contact_email: "office@growers.example.org"
      answer "charge", charge: charge
      answer "approval", approval: "no"
      answer "kinds", kinds: "one"
      answer "levels", rows: { "0" => { name: "Member", price: "20" } }
      answer "extra", extra: "no" unless charge == "free"
      answer "groups", has_groups: "yes"
    end

    # A kind with two groups, up to the question after its cards.
    def kind(number, word, *cards)
      answer "word-#{number}", word: word
      answer "names-#{number}", rows: names(*cards.map { _1[:name] })
      answer "cards-#{number}", rows: rows(*cards)
    end

    def create!
      post "#{PATH}/create"
      assert_redirected_to "/admin/readers/setup"
    end

    test "two kinds of group are named and made, with their pages, levies, friends and officers" do
      about = Page.create!(title: "About Otago", slug: "otago-branch", breadcrumb: "Otago", status_id: 100, parent: @home)
      begin_with
      assert_redirected_to "#{PATH}/word-0"
      answer "word-0", word: "Branches"
      assert_redirected_to "#{PATH}/names-0"
      follow_redirect!
      assert_select "h1", "How many branches do you have?"
      answer "names-0", rows: names("North", "South & East", "Otago")
      assert_redirected_to "#{PATH}/cards-0"
      follow_redirect!
      assert_select "h1", "Set up each branch"
      assert_select ".group_card", 3
      assert_select "#guide_form button.plain", 0
      assert_select "[data-setup-guide-target=levy][data-line='NAME levy']", 1
      answer "cards-0", rows: rows({ name: "North", description: "The <b>top</b> end", home: "make", levy: "15" },
                                   { name: "South & East", home: "make", levy: "" }, { name: "Otago", home: "use", path: "/otago-branch/", levy: "7.50" })
      assert_redirected_to "#{PATH}/about-0"
      follow_redirect!
      assert_select "#guide_example tr", /North levy/
      assert_select "legend", "Does each member have one main branch?"
      answer "about-0", main: "yes", friends: "yes", home_page: "public", officers: "yes", roles: %w[secretary president nonsense other], own_roles: "Events organiser\r\n\r\nCo-ordinator\nPresident\nevents organiser"
      answer "another-0", another: "yes"
      assert_redirected_to "#{PATH}/word-1"
      follow_redirect!
      assert_select "input[value=Branches]", 0, "taken by the first kind"
      kind 1, "Interest groups", { name: "Native trees", home: "none" }
      follow_redirect!
      assert_select "#guide_main_yes", 0, "one main group is for the whole site"
      answer "about-1", friends: "no", officers: "no"
      answer "another-1", another: "no"
      assert_redirected_to "#{PATH}/pages"
      answer "pages", publish: "no"
      assert_redirected_to "#{PATH}/check"

      assert_equal 0, RadiantReader::Group.count, "nothing's made yet"
      follow_redirect!
      assert_select "#guide_check_cards-0 h2", /Branches/
      assert_select "#guide_check_cards-0 li", "North, NZD 15.00 levy, a public page, which is its home page, and a private one"
      assert_select "#guide_check_cards-0 li", "Otago, NZD 7.50 levy, home page /otago-branch/"
      assert_select "#guide_check_cards-1 li", "Native trees, no home page yet"
      assert_select "#guide_check_special li", /Members, Past members.*Secretar/
      assert_equal ["Members, a public page with links to the groups' pages", "Members' area, a page only members can open", "The members group's home page: Members",
                    "Branches, a public page with links to the groups' pages"], css_select("#guide_check_pages li").first(4).map(&:text)
      assert_select "#guide_check_about-0 li", "Each branch can have officers: Secretary, President, Events organiser, and Co-ordinator"

      create!
      assert_match(/1 membership level or charge, 11 groups, and 7 pages made/, flash[:notice])
      members = group("Members")
      assert_equal members.id.to_s, setting("members_group_id")
      assert_equal ["Branches", "Interest groups"], members.children.pluck(:name)
      assert_equal ["North", "South & East", "Otago"], group("Branches").children.pluck(:name)
      assert_equal 3, RadiantReader::Group.where(friends: true).count
      assert_equal group("North").id, RadiantReader::Group.find_by!(name: "North Friends").parent_id
      %w[past_members non_renewed_members resigned secretary].each do |kind|
        assert_nil RadiantReader::Group.find(setting("#{kind}_group_id")).parent, "#{kind} is outside the members group"
      end
      assert_equal [true, true, "main branch"], [setting("features.main_group?"), setting("features.group_friends?"), setting("main_group_label")]
      assert_equal "secretary = #{setting("secretary_group_id")}\npresident\nevents_organiser\nco_ordinator", setting("group_roles")
      assert_equal({ "North" => 15, "South & East" => 0, "Otago" => 7.5, "Native trees" => 0 },
                   SubscriptionGroupRecord.all.to_h { [_1.group.name, _1.annual_levy.to_f] })

      top = page("/members/")
      assert_equal [top, [], ["Members"]], [members.homepage, top.groups.to_a, page("/members/members-area/").groups.map(&:name)]
      north = page("/members/branches/north/")
      assert_equal [north, page("/members/branches/south-east/"), about, nil], ["North", "South & East", "Otago", "Native trees"].map { group(_1).homepage }
      words = north.part("body").content
      assert_match "<p>The &lt;b&gt;top&lt;/b&gt; end</p>", words
      assert_match %(<r:if_member group="#{group("North").id}">), words
      shown = ->(name) { Nokogiri::HTML5.fragment(page("/members/branches/#{name}/").send(:parse, page("/members/branches/#{name}/").part("body").content)) }
      costs = shown["north"].css("li").map { _1.text.squish }
      assert_equal LevelRecord.where(kind: "level").ordered.map { "#{_1.name}: NZD #{format("%.2f", _1.annual_price)}" }, costs.select { _1.start_with?(*LevelRecord.where(kind: "level").pluck(:name)) }
      assert_equal "North levy: NZD 15.00", costs.last
      levy = SubscriptionGroupRecord.find_by!(group_id: group("North").id)
      levy.update!(annual_levy: 18)
      assert_match "North levy: NZD 18.00", shown["north"].text, "it keeps up with the levy"
      levy.update!(annual_levy: 15)
      assert_match %(<a href="/subscriptions/modify">Add North to your membership</a>), words
      assert_no_match(/levy/, shown["south-east"].text, "it's free")
      assert_equal "North members' area", page("/members/branches/north/members-area/").title
      assert_equal [[], [], [], ["North"]], [north, page("/members/branches/"), about, page("/members/branches/north/members-area/")].map { _1.groups.map(&:name) }
      assert_equal %w[Draft Draft Draft], [top, north, page("/members/branches/north/members-area/")].map { _1.status.name }

      sections = Pricing.new.subscription_groups.sections
      assert_equal ["Branches", "Interest groups"], sections.map { _1.first.name }
      assert_equal 35, Pricing.new.calculator.quote(term: Term.year(2027), level: nil, main_group: group("North").id).total.to_i
      assert_empty SetupWizard.new.problems["groups"]
    end

    test "published pages can be seen, and the kind's page lists its groups' pages" do
      begin_with charge: "invoice"
      kind 0, "Regions", { name: "East", home: "make" }, { name: "West", home: "make" }
      answer "about-0", friends: "no", officers: "no", home_page: "private"
      answer "another-0", another: "no"
      answer "pages", publish: "yes", members_home: "private"
      get "#{PATH}/check"
      assert_select "#guide_check_pages li", "Published now"
      create!
      east, members = group("East"), group("Members")
      assert_equal ["/members/members-area/", "/members/regions/east/members-area/"], [members, east].map { _1.homepage.path }
      get "/members/"
      assert_select "a[href='/become-a-member/']", "Join"
      assert_select "a[href='/account/login']", "log in"
      assert_select "li a[href='/members/regions/']", "Regions"
      assert_select "a[href*='members-area']", 0
      get "/members/regions/"
      assert_select "li a[href='/members/regions/east/']", "East"
      get "/members/regions/east/members-area/"
      assert_equal 200, response.status, "an administrator can see everything"

      reset!
      get "/members/regions/east/"
      assert_match "Welcome to East.", response.body
      assert_select "a[href='/become-a-member/']", "Join"
      assert_select "a[href*='members-area']", 0
      get "/members/regions/east/members-area/"
      assert_not_equal 200, response.status

      reset! # signing in goes back to a page that was refused
      ann = RadiantReader::Reader.create!(forename: "Ann", surname: "Smith", email: "ann@example.org", password: "Pinewood7", password_confirmation: "Pinewood7", activated_at: Time.current)
      ann.groups << [members, east]
      post "/account/reader_session", params: { reader_session: { email: "ann@example.org", password: "Pinewood7" } }
      assert_redirected_to "/members/members-area/"
      get "/members/"
      assert_select "p a[href='/members/members-area/']", "Go to the members' area"
      assert_select "li a[href*='members-area']", 0
      get "/members/regions/east/"
      assert_select "a[href='/members/regions/east/members-area/']", "Go to the members' area"
      assert_select "a[href='/become-a-member/']", 0
      get "/members/regions/east/members-area/"
      assert_match "This page is for East only.", response.body
      get "/members/regions/west/"
      assert_match "Contact us if you&#39;d like to join West.", response.body, "a member, but not in this one"
      assert_select "a[href='/become-a-member/']", 0
      get "/members/regions/west/members-area/"
      assert_no_match(/This page is for West only/, response.body)
      assert setting("secretary_group_id").blank?, "no officers, so no secretaries group"
      assert_empty SetupWizard.new.problems["groups"]
    end

    test "members who don't pay on the website aren't asked for levies or a main group" do
      begin_with charge: "free"
      kind 0, "Branches", { name: "North", home: "none", levy: "15" }
      follow_redirect!
      assert_select "#guide_main_yes", 0
      get "#{PATH}/groups"
      assert_select ".help", /an administrator puts them in/
      get "#{PATH}/cards-0"
      assert_select "[data-field=levy]", 0
      answer "about-0", friends: "no", officers: "no"
      answer "another-0", another: "no"
      assert_redirected_to "#{PATH}/check", "no pages to publish"
      create!
      assert_equal [0], SubscriptionGroupRecord.pluck(:annual_levy).map(&:to_i)
    end

    test "a site with groups adds to them, and what's there stays as it is" do
      members = RadiantReader::Group.create!(name: "Members")
      branches = RadiantReader::Group.create!(name: "Branches", parent: members)
      north = RadiantReader::Group.create!(name: "North", parent: branches, homepage: @home)
      SubscriptionGroupRecord.create!(group_id: north.id, annual_levy: 9, current_account_code: "210", advance_account_code: "830")
      secretaries = RadiantReader::Group.create!(name: "Secs")
      { "members_group_id" => members.id, "secretary_group_id" => secretaries.id, "group_roles" => "treasurer = 5\nsecretary = #{secretaries.id}" }.each { |key, value| Radiant::Config["membership.#{key}"] = value.to_s }
      before = [members, branches, north, secretaries].map { _1.reload.attributes }

      get "#{PATH}/organisation"
      begin_with
      get "#{PATH}/groups"
      assert_select "h1", "Do you want to add any groups?"
      get "#{PATH}/word-0"
      assert_select "label small", "You have this already, with 1 group"
      answer "word-0", word: "Branches"
      follow_redirect!
      assert_select "h1", "How many branches do you want to add?"
      assert_select "#guide_groups_there", /North/
      answer "names-0", rows: names("north")
      assert_select "#guide_problems p", /a group called north already/
      answer "names-0", rows: names("South")
      answer "cards-0", rows: rows({ name: "South", home: "use", path: "/", levy: "4" })
      assert_select "#guide_problems p", /home page of North already/
      answer "cards-0", rows: rows({ name: "South", home: "none", levy: "4" })
      answer "about-0", main: "no", friends: "no", officers: "yes", roles: %w[secretary president]
      answer "another-0", another: "no"
      get "#{PATH}/check"
      assert_select "#guide_check_special", 0
      assert_select "#guide_without_pages", /South/
      create!
      assert_equal %w[North South], branches.children.pluck(:name)
      assert_equal "treasurer = 5\nsecretary = #{secretaries.id}\npresident", setting("group_roles")
      assert_equal before, [members, branches, north, secretaries].map { _1.reload.attributes }
      assert_equal ["210", "830"], SubscriptionGroupRecord.find_by!(group_id: group("South").id).then { [_1.current_account_code, _1.advance_account_code] }
      assert_equal 5, RadiantReader::Group.count
    end

    test "groups that can't be made say why" do
      RadiantReader::Group.create!(name: "Friends")
      Page.create!(title: "Members", slug: "members", breadcrumb: "M", status_id: 100, parent: @home)
          .then { Page.create!(title: "Branches", slug: "branches", breadcrumb: "B", status_id: 100, parent: _1) }.then { Page.create!(title: "North", slug: "north", breadcrumb: "N", status_id: 100, parent: _1) }
      begin_with
      { { word: "" } => /Choose a word/, { word: "other", own: " " } => /Choose a word/, { word: "other", own: "friends" } => /called friends somewhere else/,
        { word: "other", own: "Members" } => /called Members somewhere else/ }.each do |params, message|
        answer "word-0", **params
        assert_response :unprocessable_entity
        assert_select "#guide_problems p", message
      end
      answer "word-0", word: "Branches"
      { ["North", ""] => /Give every branch a name/, ["North", "NORTH"] => /More than one group is called North/, ["Branches"] => /More than one group is called Branches/,
        ["Resigned", "x"] => /called Resigned already/ }.each do |list, message|
        answer "names-0", rows: names(*list)
        assert_select "#guide_problems p", message
      end
      answer "names-0", rows: names("North", "South")
      { [{ home: "make" }, { home: "none" }] => /a page at \/members\/branches\/north\/ already/, [{ home: "use" }, {}] => /choose which page/,
        [{ home: "use", path: "/nowhere" }, {}] => /no page at \/nowhere/, [{ home: "use", path: "/members/branches/" }, { home: "use", path: "/members/branches" }] => /Two groups have/,
        [{ levy: "lots" }, {}] => /type its levy as a number/, [{ home: "what" }, {}] => /choose whether/ }.each do |cards, message|
        answer "cards-0", rows: rows({ name: "North", **cards[0] }, { name: "South", **cards[1] })
        assert_response :unprocessable_entity
        assert_select "#guide_problems p", message
      end
      answer "cards-0", rows: rows({ name: "North", home: "none", levy: "" }, { name: "South", home: "none" })
      answer "about-0", friends: "no"
      assert_select "#guide_problems p", "Answer every question to go on."
      answer "about-0", main: "no", friends: "no", officers: "yes"
      assert_select "#guide_problems p", "Choose which officers they have."
      answer "about-0", main: "no", friends: "no", officers: "yes", roles: %w[secretary other], own_roles: " \n"
      assert_select "#guide_problems p", /Type what your other officers are called/
      answer "about-0", main: "no", friends: "no", officers: "yes", roles: %w[other], own_roles: "Trustee\n2nd in charge"
      assert_select "#guide_problems p", /2nd in charge: start the name with a letter/
      assert_select "#guide_own_roles", /Trustee/
      get "#{PATH}/word-1"
      assert_redirected_to "#{PATH}/about-0"
      get "#{PATH}/word-99"
      assert_response :not_found
      assert_equal 1, RadiantReader::Group.count
    end

    test "the members group's home page, or a page at /members/, is used for the pages below it" do
      there = Page.create!(title: "Members' area", slug: "members", breadcrumb: "M", status_id: 100, parent: @home)
      begin_with
      kind 0, "Teams", { name: "Reds", home: "make" }, { name: "Blues", home: "make" }
      answer "about-0", main: "no", friends: "no", officers: "no"
      answer "another-0", another: "no"
      answer "pages", publish: "yes"
      get "#{PATH}/check"
      assert_select "#guide_check_pages li", "Your page at /members/ is used, and the groups' pages go below it"
      create!
      assert_equal there, group("Members").homepage
      assert_empty there.reload.groups, "it keeps its access"
      assert_equal ["Members' area", "Teams"], there.children.map(&:title).sort
      assert_equal %w[Blues Reds], page("/members/teams/").children.map(&:title).sort

      # Adding to them later goes to the same place.
      answer "groups", has_groups: "yes"
      kind 0, "Teams", { name: "Greens", home: "make" }
      answer "about-0", main: "no", friends: "no", officers: "no"
      answer "another-0", another: "no"
      answer "pages", publish: "yes"
      get "#{PATH}/check"
      assert_select "#guide_check_pages li", 1
      pages = Page.count
      create!
      assert_equal pages + 2, Page.count
      assert_equal "/members/teams/greens/", group("Greens").homepage.path
    end

    test "where the members group's home page is private, the groups' pages go below the public page above it" do
      open = Page.create!(title: "Members", slug: "members", breadcrumb: "M", status_id: 100, parent: @home)
      shut = Page.create!(title: "Membership", slug: "membership", breadcrumb: "M", status_id: 100, parent: open)
      members = RadiantReader::Group.create!(name: "Everyone", homepage: shut)
      shut.groups << members
      Radiant::Config["membership.members_group_id"] = members.id.to_s
      begin_with
      kind 0, "Teams", { name: "Reds", home: "make" }
      answer "about-0", main: "no", friends: "no", officers: "no"
      answer "another-0", another: "no"
      get "#{PATH}/pages"
      assert_select "#guide_members_home_public", 0, "it has a home page"
      answer "pages", publish: "yes"
      create!
      assert_equal "/members/teams/reds/", group("Reds").homepage.path
      assert_equal shut, members.reload.homepage
      assert_equal 1, shut.reload.groups.size
    end

    test "names keep the rest of each group's answers, and all of it goes if anything fails" do
      begin_with
      kind 0, "Branches", { name: "North", home: "make", levy: "15" }, { name: "South", home: "make" }
      answer "names-0", rows: names("Northland", "South")
      get "#{PATH}/cards-0"
      assert_select "#guide_rows_0_levy[value='15']"
      answer "cards-0", rows: rows({ name: "Northland", home: "make", levy: "15" }, { name: "South", home: "make" })
      answer "about-0", main: "no", friends: "yes", officers: "no"
      answer "another-0", another: "no"
      # Taken since: a friends group's name isn't checked before.
      RadiantReader::Group.create!(name: "South Friends")
      post "#{PATH}/create"
      assert_response :unprocessable_entity
      assert_select "#guide_problems p", /South Friends/
      assert_equal [1, 1, 0, 1], [RadiantReader::Group.count, Page.count, LevelRecord.count, SetupAnswers.count]
      assert setting("members_group_id").blank?
      assert setting("name").blank?
    end
  end
end
