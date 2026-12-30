require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/guide_answers"

module RadiantMembershipManager
  # The guided setup's groups: their kinds, home pages, levies, friends and
  # officers.
  class AdminSetupGuideGroupsTest < ActionDispatch::IntegrationTest
    include AdminPages
    include GuideAnswers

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
      answer "numbers", numbers: "no"
      answer "address", address: "magazine"
      answer "kinds", kinds: "one"
      answer "levels", rows: { "0" => { name: "Member", price: "20" } }
      answer "extra", extra: "no" unless charge == "free"
      the_rest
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
      assert_redirected_to "#{PATH}/newsletter"
      get "#{PATH}/check"

      assert_equal 0, RadiantReader::Group.count, "nothing's made yet"
      assert_select "#guide_check_cards-0 h2", /Branches/
      assert_select "#guide_check_cards-0 li", "North, NZD 15.00 levy, a public page, which is its home page, and a private one"
      assert_select "#guide_check_cards-0 li", "Otago, NZD 7.50 levy, home page /otago-branch/"
      assert_select "#guide_check_cards-1 li", "Native trees, no home page yet"
      assert_select "#guide_check_special li", /Members, Past members.*Secretar/
      assert_equal ["Members, a public page with links to the groups' pages", "Members' area, a page only members can open", "The members group's home page: Members",
                    "Branches, a public page with links to the groups' pages"], css_select("#guide_check_pages li").first(4).map(&:text)
      assert_select "#guide_check_about-0 li", "Each branch can have officers: Secretary, President, Events organiser, and Co-ordinator"

      create!
      assert_match(/1 membership level or charge, 12 groups, and 7 pages made/, flash[:notice])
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
      assert_empty SetupGroups.problems(RadiantMembershipManager.organisation)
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
      assert_empty SetupGroups.problems(RadiantMembershipManager.organisation)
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
      assert_redirected_to "#{PATH}/newsletter", "no pages to publish"
      create!
      assert_equal [0], SubscriptionGroupRecord.pluck(:annual_levy).map(&:to_i)
    end

    # A site that has Teams (Seniors, with a home page and levy, and Juniors)
    # and Coaches (one, with neither).
    def a_site_with_groups
      @members = RadiantReader::Group.create!(name: "Members")
      @teams = RadiantReader::Group.create!(name: "Teams", parent: @members)
      @page = Page.create!(title: "Seniors", slug: "seniors", breadcrumb: "S", status_id: 100, parent: @home)
      @seniors = RadiantReader::Group.create!(name: "Seniors", parent: @teams, homepage: @page)
      @juniors = RadiantReader::Group.create!(name: "Juniors", parent: @teams)
      @coaches = RadiantReader::Group.create!(name: "Coaches", parent: @members)
      @coach = RadiantReader::Group.create!(name: "Seniors coach", parent: @coaches)
      RadiantReader::Group.create!(name: "Seniors Friends", parent: @seniors, friends: true)
      SubscriptionGroupRecord.create!(group_id: @seniors.id, annual_levy: 9, current_account_code: "210", advance_account_code: "830")
      secretaries = RadiantReader::Group.create!(name: "Secs")
      { "members_group_id" => @members.id, "secretary_group_id" => secretaries.id, "group_roles" => "treasurer = 5\nsecretary = #{secretaries.id}" }.each { |key, value| Radiant::Config["membership.#{key}"] = value.to_s }
    end

    def as_it_is(group, **more)
      levy = SubscriptionGroupRecord.find_by(group_id: group.id)
      { id: group.id, name: group.name, description: group.description.to_s, home: group.homepage ? "use" : "none", path: group.homepage&.path.to_s, levy: levy ? format("%.2f", levy.annual_levy) : "", **more }
    end

    def everything = [RadiantReader::Group, Page, SubscriptionGroupRecord, LevelRecord].map { |kind| kind.order(:id).map { _1.attributes.except("updated_at", "lock_version") } }

    def setup_a_site_with_groups
      a_site_with_groups
      begin_with
    end

    test "a site's groups come back, and going through them without a change changes nothing" do
      setup_a_site_with_groups
      get "#{PATH}/check"
      post "#{PATH}/create"
      before = everything
      get "#{PATH}/groups"
      assert_select "h1", "Your groups"
      assert_equal ["Teams Seniors and Juniors", "Coaches Seniors coach"], css_select("#guide_kinds li div").map { _1.text.squish }
      assert_select "#guide_kinds button", 2
      assert_select "#guide_tree li", /Juniors/
      answer "groups", go: "names-0"
      assert_redirected_to "#{PATH}/names-0"
      follow_redirect!
      assert_select "h1", "Your teams"
      assert_select "#guide_count[min='2'][value='2']"
      answer "names-0", rows: rows({ id: @seniors.id, name: "Seniors" }, { id: @juniors.id, name: "Juniors" })
      assert_redirected_to "#{PATH}/cards-0"
      follow_redirect!
      assert_select "#guide_rows_0_levy[value='9.00']"
      assert_select "#guide_rows_0_path[value='/seniors/']"
      assert_select "#guide_rows_0_home option[selected]", "Use a page I have"
      answer "cards-0", rows: rows(as_it_is(@seniors), as_it_is(@juniors))
      assert_redirected_to "#{PATH}/about-0"
      follow_redirect!
      assert_select "#guide_roles_there", /Treasurer and Secretary/
      assert_select "#guide_role_secretary", 0
      answer "about-0", main: "no", friends: "no", officers: "yes"
      assert_redirected_to "#{PATH}/groups"
      get "#{PATH}/check"
      assert_select "#guide_nothing"
      answer "groups"
      assert_redirected_to "#{PATH}/newsletter"
      assert_equal before, everything
    end

    test "groups can be renamed, described, priced and given friends, and more can be added beside them" do
      setup_a_site_with_groups
      get "#{PATH}/check"
      post "#{PATH}/create"
      answer "names-0", rows: rows({ id: @seniors.id, name: "Seniors" }, { id: @juniors.id, name: "Seniors coach" })
      assert_select "#guide_problems p", /More than one group is called Seniors coach/
      answer "names-0", rows: rows({ id: @seniors.id, name: "Premiers" }, { id: @juniors.id, name: "Juniors" }, { name: "Masters" })
      answer "cards-0", rows: rows(as_it_is(@seniors, name: "Premiers", description: "The top team", levy: "12"), as_it_is(@juniors), { name: "Masters", home: "none", levy: "5" })
      answer "about-0", main: "no", friends: "yes", officers: "yes", roles: %w[president]
      get "#{PATH}/check"
      assert_equal ["New: Masters, NZD 5.00 levy, no home page yet",
                    "Seniors: name Premiers (now: Seniors), description The top team (now: blank), yearly levy NZD 12.00 (now: NZD 9.00)"],
                   css_select("#guide_check_cards-0 li").map { _1.text.squish }
      assert_select "#guide_check_cards-1", 0
      assert_select "#guide_without_pages", /Masters/
      assert_equal "Seniors", @seniors.reload.name, "not until it's agreed to"
      create!
      assert_match(/1 group and 1 change made/, flash[:notice])
      assert_equal ["Premiers", "The top team", @page], @seniors.reload.then { [_1.name, _1.description, _1.homepage] }
      assert_equal ["Juniors Friends", "Masters Friends", "Premiers Friends"], RadiantReader::Group.where(friends: true).pluck(:name).sort
      assert_equal [[12, "210"], [5, "210"]], [@seniors, group("Masters")].map { SubscriptionGroupRecord.find_by!(group_id: _1.id).then { |l| [l.annual_levy.to_i, l.current_account_code] } }
      assert_equal @teams, group("Masters").parent
      assert_not SubscriptionGroupRecord.exists?(group_id: @juniors.id), "a blank levy that was blank stays so"
      assert_match(/\npresident\z/, setting("group_roles"))
    end

    test "a group's home page can be the same as another's, whether or not that one is made yet" do
      setup_a_site_with_groups
      get "#{PATH}/cards-1"
      assert_equal ["Choose a group", "Seniors", "Juniors"], css_select("#guide_rows_0_same option").map(&:text)
      answer "cards-1", rows: rows(as_it_is(@coach, home: "same", same: ""))
      assert_select "#guide_problems p", /Seniors coach: choose which group's home page/
      answer "cards-1", rows: rows(as_it_is(@coach, home: "same", same: "id:#{@juniors.id}"))
      assert_select "#guide_problems p", /needs a home page of its own/
      answer "cards-1", rows: rows(as_it_is(@coach, home: "same", same: "id:#{@seniors.id}"))
      answer "groups", go: "add"
      assert_redirected_to "#{PATH}/word-2"
      kind 2, "Interest groups", { name: "Umpires", home: "make" }, { name: "Scorers", home: "same", same: "name:Umpires" }
      answer "about-2", main: "no", friends: "no", officers: "no", home_page: "private"
      assert_redirected_to "#{PATH}/groups"
      # The name stands for it until it's made, so it's followed.
      answer "names-2", rows: names("Referees", "Scorers")
      answer "pages", publish: "yes"
      get "#{PATH}/check"
      assert_select "#guide_check_cards-1 li", "Seniors coach: home page the same as Seniors (now: no home page yet)"
      assert_select "#guide_check_cards-2 li", "Scorers, the same home page as Referees"
      assert_select ".guide_sharing", 2
      assert_select "#guide_check_cards-2 li", "Scorers can open Referees members' area"
      create!
      assert_equal @page, @coach.reload.homepage
      assert_equal group("Referees").homepage, group("Scorers").homepage
      assert_equal %w[Referees Scorers], group("Referees").homepage.groups.map(&:name).sort, "its private page opens for both"
      both = "#{group("Referees").id}, #{group("Scorers").id}"
      assert_equal 2, page("/members/interest-groups/referees/").part("body").content.scan(%(_member group="#{both}">)).size, "and both see the link to it"
      get "#{PATH}/cards-1"
      assert_select "#guide_rows_0_path[value='/seniors/']"
    end

    # Seniors with a public home page linking to a private one, as setup makes.
    def with_a_members_area
      setup_a_site_with_groups
      get "#{PATH}/check"
      post "#{PATH}/create"
      @area = Page.create!(title: "Seniors members' area", slug: "members-area", breadcrumb: "A", status_id: 100, parent: @page)
      @area.groups << @seniors
      @words = %(<p>Mine</p>\n<r:if_member group="#{@seniors.id}">link</r:if_member><r:unless_member group='Seniors'>join</r:unless_member><r:if_member>all</r:if_member><r:if_member group="#{@coaches.id}">other</r:if_member>)
      @page.parts.create!(name: "body", content: @words)
    end

    test "a group kept out of a members' area is asked about again only with another home page" do
      with_a_members_area
      share_with_seniors area: "no"
      create!
      assert_equal @page, @coach.reload.homepage
      assert_equal "#{@coach.id}:#{@page.id}", Radiant::Config[SetupGuideGroups::KEPT_OUT]
      get "#{PATH}/check"
      assert_select "#guide_nothing"

      # Ticking it lets the group in, and forgets.
      answer "cards-1", rows: rows(as_it_is(@coach, area: "yes"))
      create!
      assert_equal [@seniors, @coach], @area.reload.groups.sort_by(&:id)
      assert_equal "", Radiant::Config[SetupGuideGroups::KEPT_OUT].to_s

      Radiant::Config[SetupGuideGroups::KEPT_OUT] = "#{@coach.id}:#{@area.id}"
      @area.groups.delete(@coach)
      get "#{PATH}/check"
      assert_equal ["Seniors coach can open Seniors members' area"], css_select("#guide_check_cards-1 li").map(&:text)
    end

    def share_with_seniors(**more) = answer("cards-1", rows: rows(as_it_is(@coach, home: "same", same: "id:#{@seniors.id}", **more)))

    test "a group that shares a home page can open its members' area, and sees the link to it" do
      with_a_members_area
      share_with_seniors area: "yes"
      get "#{PATH}/check"
      assert_equal ["Seniors coach: home page the same as Seniors (now: no home page yet)", "Seniors coach can open Seniors members' area"], css_select("#guide_check_cards-1 li").map { _1.text.squish }
      assert_equal [@seniors], @area.reload.groups.to_a, "not until it's agreed to"
      create!
      assert_match "1 change made", flash[:notice]
      assert_equal [@seniors, @coach], @area.reload.groups.sort_by(&:id)
      assert_empty @page.reload.groups, "the public page stays public"
      assert_equal @words.sub(%("#{@seniors.id}"), %("#{@seniors.id}, #{@coach.id}")).sub("'Seniors'", "'Seniors, #{@coach.id}'"), @page.part("body").content
      get "#{PATH}/check"
      assert_select "#guide_nothing"
    end

    test "groups that share a home page already are offered its members' area, and can be left out" do
      with_a_members_area
      @coach.update!(homepage: @page)
      get "#{PATH}/check"
      assert_equal ["Seniors coach can open Seniors members' area"], css_select("#guide_check_cards-1 li").map(&:text)
      get "#{PATH}/cards-1"
      assert_select "p:not(.when_same) #guide_rows_0_area[checked]", 1
      answer "cards-1", rows: rows(as_it_is(@coach, area: "no"))
      get "#{PATH}/check"
      assert_equal ["Seniors coach can't open Seniors members' area, unless you tick its box later"], css_select("#guide_check_cards-1 li").map(&:text)
      create!
      assert_match "1 change made", flash[:notice]
      assert_equal [@seniors], @area.reload.groups.to_a

      # That's remembered once the answers are gone.
      assert_equal 0, SetupAnswers.count
      get "#{PATH}/check"
      assert_select "#guide_nothing"
      get "#{PATH}/cards-1"
      assert_select "p:not(.when_same) #guide_rows_0_area:not([checked])", 1
      answer "cards-1", rows: rows(as_it_is(@coach, area: "yes"))
      get "#{PATH}/check"
      assert_equal ["Seniors coach can open Seniors members' area"], css_select("#guide_check_cards-1 li").map(&:text)

      # Let in by hand, so only the link is left to do.
      @area.groups << @coach
      get "#{PATH}/check"
      assert_equal ["Seniors coach sees the link to the members' area on the Seniors page"], css_select("#guide_check_cards-1 li").map(&:text)
      create!
      assert_equal 2, @area.reload.groups.size
      assert_match %(<r:if_member group="#{@seniors.id}, #{@coach.id}">), @page.reload.part("body").content
    end

    test "a page that's for some other group stays as it is" do
      with_a_members_area
      @area.groups = [@coaches]
      share_with_seniors
      get "#{PATH}/check"
      assert_select "#guide_check_cards-1 li", 1
      create!
      assert_equal @page, @coach.reload.homepage
      assert_equal [@coaches], @area.reload.groups.to_a
      assert_equal @words, @page.reload.part("body").content
    end

    test "a shared home page that's the members' area itself opens, and the public page above links to it" do
      with_a_members_area
      @seniors.update!(homepage: @area)
      share_with_seniors
      get "#{PATH}/check"
      assert_select ".guide_shut_out", 0
      create!
      assert_equal @area, @coach.reload.homepage
      assert_equal 2, @area.reload.groups.size
      assert_match "#{@seniors.id}, #{@coach.id}", @page.reload.part("body").content
    end

    test "two groups can't each have the other's home page, and one that's left out is forgotten" do
      setup_a_site_with_groups
      answer "cards-0", rows: rows(as_it_is(@seniors, home: "same", same: "id:#{@juniors.id}"), as_it_is(@juniors, home: "same", same: "id:#{@seniors.id}"))
      assert_response :unprocessable_entity
      assert_select "#guide_problems p", 2
      answer "cards-0", rows: rows(as_it_is(@seniors), as_it_is(@juniors, home: "use", path: "/seniors/"))
      get "#{PATH}/groups"
      answer "groups", go: "add"
      answer "word-2", word: "other", own: "teams"
      assert_select "#guide_problems p", /You have teams already/
      get "#{PATH}/groups"
      assert_select "#guide_kinds li", 3
      answer "groups", go: "leave-2"
      assert_redirected_to "#{PATH}/groups"
      follow_redirect!
      assert_select "#guide_kinds li", 2
      get "#{PATH}/check"
      assert_select ".guide_sharing", "Juniors will share its home page with Seniors, so they share officers and group admins too."
      create!
      assert_equal @page, @juniors.reload.homepage
    end

    test "a changed home page keeps the old page, and says who can't open the new one" do
      setup_a_site_with_groups
      shut = Page.create!(title: "Committee", slug: "committee", breadcrumb: "C", status_id: 100, parent: @home)
      shut.groups << @coaches
      answer "cards-0", rows: rows(as_it_is(@seniors, home: "use", path: "/committee/"), as_it_is(@juniors))
      get "#{PATH}/check"
      assert_select "#guide_moving_0", /Seniors/
      assert_select ".guide_shut_out", /Seniors: its members can't all open "Committee"/
      create!
      assert_equal shut, @seniors.reload.homepage
      assert Page.exists?(@page.id)
      answer "cards-0", rows: rows(as_it_is(@seniors, home: "none"), as_it_is(@juniors))
      get "#{PATH}/check"
      assert_select "#guide_check_cards-0 li", "Seniors: home page no home page yet (now: /committee/)"
      create!
      assert_nil @seniors.reload.homepage
      assert Page.exists?(shut.id)
    end

    test "groups directly below the members group can be changed too" do
      members = RadiantReader::Group.create!(name: "Members")
      north = RadiantReader::Group.create!(name: "North", parent: members)
      SubscriptionGroupRecord.create!(group_id: north.id, annual_levy: 0, current_account_code: "210")
      Radiant::Config["membership.members_group_id"] = members.id.to_s
      begin_with
      get "#{PATH}/groups"
      assert_select "#guide_kinds li", 1
      answer "names-0", rows: rows({ id: north.id, name: "North" }, { name: "South" })
      answer "cards-0", rows: rows(as_it_is(north, levy: "3"), { name: "South", home: "make", levy: "" })
      answer "about-0", main: "no", friends: "no", officers: "no"
      answer "pages", publish: "yes"
      create!
      assert_equal %w[North South], members.children.pluck(:name).sort
      assert_equal "/members/south/", group("South").homepage.path
      assert_equal 3, SubscriptionGroupRecord.find_by!(group_id: north.id).annual_levy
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
        [{ home: "use", path: "/nowhere" }, {}] => /no page at \/nowhere/, [{ home: "same", same: "name:North" }, {}] => /choose which group's/,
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
      get "#{PATH}/word-999"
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
      now = [group("Reds"), group("Blues")].map { as_it_is(_1) }
      answer "names-0", rows: rows(*now.map { _1.slice(:id, :name) }, { name: "Greens" })
      answer "cards-0", rows: rows(*now, { name: "Greens", home: "make" })
      answer "about-0", main: "no", friends: "no", officers: "no"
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
