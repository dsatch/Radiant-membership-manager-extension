module RadiantMembershipManager
  # The guided setup's groups (SetupGuide; Dean, 27 December 2026): one or
  # more kinds, such as Branches and Interest groups, each a heading below
  # the members group with its groups below it. A group can have a home page
  # (one there is, or one made here), a levy, friends and officers.
  #
  # What's there stays as it is: a kind can add to a heading there already,
  # and a page that's chosen keeps its own access.
  #
  # New pages come in twos: a public one that says what the group is, and a
  # private one below it for its members. Either can be the group's home
  # page. The members group has the same, with the groups' pages below its
  # public one, by their kind.
  class SetupGuideGroups
    QUESTIONS = %w[word names cards about another].freeze
    ROW = %w[name description home path levy code].freeze
    WORDS = ["Branches", "Regions", "Teams", "Interest groups"].freeze
    OTHER = "other".freeze
    ROLES = %w[secretary president treasurer newsletter_editor].freeze
    # The groups every organisation with members needs.
    SPECIAL = %w[members past_members non_renewed_members resigned].freeze
    # The address of each private page, below its public one.
    AREA = "members-area".freeze
    # Links to the pages below a page, but for the private one.
    LIST = "<ul>\n<r:children:each>\n<r:unless_path matches=\"/#{AREA}/$\"><li><r:link /></li></r:unless_path>\n</r:children:each>\n</ul>".freeze
    MOST = 100
    MOST_KINDS = 6

    # The groups made, and the pages made for them.
    Made = Data.define(:groups, :pages)

    def initialize(guide) = @guide = guide

    # Each kind's answers, as saved. The first is there from the start, and
    # each after it when the one before says there's another.
    def kinds
      return [] unless @guide["has_groups"] == "yes"

      saved = Array(@guide["group_kinds"])
      count = saved.take(MOST_KINDS - 1).take_while { _1["another"] == "yes" }.size + 1
      Array.new(count) { |i| saved[i] || {} }
    end

    def questions = kinds.each_index.flat_map { |i| QUESTIONS.map { "#{_1}-#{i}" } }

    # Puts a question's answers in with the rest of its kind's.
    def merge(question, posted)
      base, i = self.class.split(question)
      all = Array(@guide["group_kinds"]).map(&:dup)
      (all.size..i).each { all << {} }
      all[i] = all[i].merge(given(base, posted, all[i]))
      all
    end

    def self.split(question)
      base, i = question.to_s.split("-", 2)
      [base, i.to_i] if QUESTIONS.include?(base) && i.to_s.match?(/\A\d\z/)
    end

    # What a kind is called, in the plural, and one of them.
    def word(i) = (kinds.dig(i, "word") == OTHER ? kinds.dig(i, "own") : kinds.dig(i, "word")).to_s
    def one(i) = in_a_sentence(word(i).singularize)
    def many(i) = in_a_sentence(word(i))

    def rows(i)
      typed = Array(kinds.dig(i, "rows"))
      typed.any? ? typed : [{}, {}]
    end

    # The headings the site has, with how many groups each has.
    def headings = @headings ||= (members ? members.children.where(friends: false).map { |g| [g, g.children.where(friends: false).to_a] } : [])

    def heading(i) = headings.find { |g, _| g.name.to_s.casecmp?(word(i)) }

    # Members choose their groups, and pay their levies, only as they pay
    # on the website. Otherwise staff put them in.
    def chosen_by_members? = @guide["charge"] == "website"

    # One main group each is for the whole site, so it's asked once.
    def asks_main?(i) = chosen_by_members? && !organisation.main_group? && kinds.take(i).none? { _1["main"] == "yes" }

    def main_kind = kinds.each_index.find { |i| asks_main?(i) && kinds[i]["main"] == "yes" }
    def friends?(i) = kinds.dig(i, "friends") == "yes"

    # The officers a kind's groups have, as the setting names them, and what
    # each is called. An organisation can add its own, one to a line.
    def roles(i) = role_names(i).keys

    def role_names(i)
      return {} unless kinds.dig(i, "officers") == "yes"

      ticked = Array(kinds.dig(i, "roles"))
      own = ticked.include?(OTHER) ? own_roles(i) : []
      (ROLES & ticked).to_h { [_1, gt("groups.roles.#{_1}")] }.merge(own.to_h { [role_key(_1), _1] }) { |_, usual, _| usual }
    end

    # The groups that need a home page for their officers, and have none.
    def without_pages(i) = roles(i).any? ? rows(i).reject { %w[make use].include?(_1["home"]) }.map { _1["name"] } : []

    def pages_to_make = kinds.each_index.flat_map { |i| rows(i).select { _1["home"] == "make" } }

    # Whether a kind's home page is its groups' private page, not the public
    # one. Asked when pages are to be made for it.
    def asks_home?(i) = rows(i).any? { _1["home"] == "make" }
    def private_home?(i) = kinds.dig(i, "home_page") == "private"

    # The members group's own pages are made with the first of its groups',
    # unless it has a home page.
    def members_page_to_use = (page_at("/#{slug(members_name)}/") unless members&.homepage)
    def makes_members_pages? = pages_to_make.any? && members&.homepage.nil?
    def asks_members_home? = makes_members_pages? && !members_page_to_use&.restricted?

    # What's made or used above the groups' own pages, as [what, its title
    # or address], with the members group's first.
    def pages_above
      return [] if pages_to_make.empty?

      found = []
      if makes_members_pages?
        there = members_page_to_use
        found << (there ? [:used, there.path] : [:public, members_name])
        found << [:private, area_title] if asks_members_home? && !there&.children&.exists?(slug: AREA)
        found << [:home, asks_members_home? && @guide["members_home"] == "private" ? area_title : there&.title || members_name]
      end
      found + kinds.each_index.select { asks_home?(_1) && !kind_page(_1) }.map { [:public, word(_1)] }
    end

    # The special groups to make or use, as setting => group's name.
    def special
      return {} if members

      wanted = SPECIAL
      wanted += ["secretary"] if secretaries?
      choices = SetupGroups.new.rows.index_by(&:kind)
      wanted.reject { choices[_1].group }.to_h { [_1, choices[_1]] }
    end

    def secretary_to_make = (SetupGroups.new.rows.find { _1.kind == "secretary" } if members && secretaries? && !set_group("secretary"))
    def special_rows = [*special.values, *secretary_to_make]

    # The group a member's levy is shown for, beside the prices.
    def example_levy
      row = rows(0).first if chosen_by_members? && kinds.any?
      amount = row && @guide.price(row["levy"])
      [gt("groups.levy_line", name: row["name"]), amount, "levy"] if amount&.positive? && row["name"].present?
    end

    # The settings that would change, but for the ids of groups to be made.
    def settings
      new = {}
      if (i = main_kind)
        new["membership.features.main_group?"] = "true"
        new["membership.main_group_label"] = gt("groups.main_label", one: one(i))
      end
      new["membership.features.group_friends?"] = "true" if kinds.each_index.any? { friends?(_1) }
      new["membership.group_roles"] = roles_setting if roles_to_add.any?
      new
    end

    def roles_to_add = kinds.each_index.flat_map { roles(_1) }.uniq - organisation.group_roles.keys

    def problems(question)
      base, i = self.class.split(question)
      send(:"#{base}_problems", i)
    end

    # Makes them all, in the caller's transaction. Raises if one won't save.
    def create!(publish:)
      made = Made.new(groups: 0, pages: 0)
      special_rows.each { |row| made = made.with(groups: made.groups + 1) if make_special(row) }
      @members = nil
      made = made.with(pages: pages_above.count { |what, _| %i[public private].include?(what) })
      members.update!(homepage: members_pages(publish)) if makes_members_pages?
      kinds.each_index do |i|
        top = heading(i)&.first || group!(word(i), parent: members).tap { made = made.with(groups: made.groups + 1) }
        rows(i).each do |row|
          group = group!(row["name"], parent: top, description: row["description"].presence)
          levy!(group, row)
          RadiantReader::Group.create!(name: I18n.t("radiant_membership_manager.friends.group_name", group: group.name), parent: group, friends: true) if friends?(i)
          made = made.with(groups: made.groups + 1)
          next unless (home = home_page(group, row, publish, i))

          group.update!(homepage: home)
          made = made.with(pages: made.pages + 2) if row["home"] == "make"
        end
      end
      made
    end

    private

    def gt(key, **) = I18n.t("radiant_membership_manager.admin.setup_guide.#{key}", **)
    def organisation = @organisation ||= RadiantMembershipManager.organisation
    # "Interest groups" as "interest groups", leaving names such as "NZ Clubs".
    def in_a_sentence(words) = words.match?(/[[:upper:]].*[[:upper:]]/) ? words : words.downcase
    def set_group(kind) = RadiantReader::Group.find_by(id: ::Radiant::Config[SetupGroups.key(kind)].presence)
    def members = @members ||= set_group("members")
    def secretaries? = kinds.each_index.any? { roles(_1).include?("secretary") }

    def given(base, posted, now)
      text = ->(key) { posted[key].to_s.strip }
      case base
      when "word" then { "word" => text["word"], "own" => text["own"] }
      when "names", "cards" then { "rows" => typed_rows(posted["rows"], Array(now["rows"])) }
      when "about" then { "main" => text["main"], "friends" => text["friends"], "officers" => text["officers"], "home_page" => text["home_page"], "roles" => [*ROLES, OTHER] & Array(posted["roles"]).map(&:to_s),
                           "own_roles" => posted["own_roles"].to_s.gsub("\r\n", "\n").strip }
      when "another" then { "another" => text["another"] }
      end
    end

    # The names and the cards are the same rows, so each keeps what the
    # other has.
    def typed_rows(posted, now)
      posted = posted.respond_to?(:values) ? posted.values : Array(posted)
      posted.first(MOST).each_with_index.map do |row, i|
        ROW.to_h { |field| [field, row.key?(field) ? row[field].to_s.strip : now.dig(i, field).to_s] }
      end
    end

    def word_problems(i)
      return [gt("problems.word")] if word(i).blank?
      return [gt("problems.word_twice", word: word(i))] if kinds.take(i).each_index.any? { word(_1).casecmp?(word(i)) }

      there = RadiantReader::Group.all.find { _1.name.to_s.casecmp?(word(i)) }
      return [gt("problems.word_taken", word: word(i))] if there && heading(i).nil?
      return [gt("problems.word_levy", word: word(i))] if there && SubscriptionGroupRecord.exists?(group_id: there.id)
      return [gt("problems.word_taken", word: word(i))] if special_names.any? { _1.casecmp?(word(i)) }

      []
    end

    def names_problems(i)
      names = rows(i).map { _1["name"].to_s }
      return [gt("problems.group_names", one: one(i))] if names.any?(&:blank?)

      there = RadiantReader::Group.pluck(:name).map(&:to_s) + special_names
      found = names.select { |name| there.any? { _1.casecmp?(name) } }.uniq(&:downcase).map { gt("problems.group_there", name: _1) }
      others = kinds.each_index.flat_map { |k| [word(k), *(rows(k).map { _1["name"].to_s } if k <= i)] }.map(&:downcase).tally
      found + names.uniq(&:downcase).select { others[_1.downcase] > 1 }.map { gt("problems.group_twice", name: _1) }
    end

    def cards_problems(i)
      found = names_problems(i)
      return found if found.any?

      rows(i).each do |row|
        found << gt("problems.home", name: row["name"]) unless ["", "none", "make", "use"].include?(row["home"].to_s)
        found << gt("problems.levy", name: row["name"]) if chosen_by_members? && row["levy"].present? && @guide.price(row["levy"]).nil?
        found << gt("problems.group_code", name: row["name"]) if chosen_by_members? && @guide.asks_codes? && row["code"].blank?
        found.concat(chosen_page_problems(row)) if row["home"] == "use"
        found.concat(new_page_problems(row, i)) if row["home"] == "make"
      end
      found + shared_pages(i)
    end

    def chosen_page_problems(row)
      return [gt("problems.which_page", name: row["name"])] if row["path"].blank?

      page = page_at(row["path"]) or return [gt("problems.no_page_there", name: row["name"], path: row["path"])]
      other = RadiantReader::Group.find_by(homepage_id: page.id)
      other ? [gt("problems.page_taken", path: row["path"], group: other.name)] : []
    end

    def new_page_problems(row, i)
      return [gt("problems.no_root")] unless ::Page.root

      top = kind_page(i)
      top && top.children.exists?(slug: slug(row["name"])) ? [gt("problems.page_there", name: row["name"], path: "#{top.path}#{slug(row["name"])}/")] : []
    end

    # Two of the new groups with one home page, or one address.
    def shared_pages(i)
      chosen = kinds.take(i + 1).each_index.flat_map { |k| rows(k).select { _1["home"] == "use" } }.map { page_at(_1["path"]) }.compact
      found = chosen.tally.select { _2 > 1 }.keys.map { gt("problems.page_twice", path: _1.path) }
      slugs = rows(i).select { _1["home"] == "make" }.map { slug(_1["name"]) }.tally.select { _2 > 1 }.keys
      found + slugs.map { gt("problems.slug_twice", slug: _1) }
    end

    def about_problems(i)
      kind = kinds[i]
      asked = %w[friends officers]
      asked.unshift("main") if asks_main?(i)
      return [gt("problems.answer_all")] unless asked.all? { %w[yes no].include?(kind[_1]) }

      return [] unless kind["officers"] == "yes"

      own = own_roles(i) if Array(kind["roles"]).include?(OTHER)
      return [gt("problems.own_roles")] if own&.empty?

      wrong = own.to_a.reject { role_key(_1).match?(/\A[a-z]/) }
      return wrong.map { gt("problems.own_role", name: _1) } if wrong.any?

      roles(i).empty? ? [gt("problems.roles")] : []
    end

    def another_problems(i) = %w[yes no].include?(kinds.dig(i, "another")) ? [] : [gt("problems.choose")]

    def special_names = @special_names ||= special.values.reject { _1.choice != SetupGroups::NEW }.map(&:name)

    def own_roles(i) = kinds.dig(i, "own_roles").to_s.lines.map(&:strip).reject(&:empty?).uniq { role_key(_1) }

    # An officer as the setting and the page's field name it, as in
    # events_organiser_reader_id.
    def role_key(name) = name.parameterize(separator: "_").gsub(/[^a-z0-9_]/, "_")

    def members_name = members&.name || special["members"]&.name.to_s

    def slug(name) = name.to_s.parameterize.first(100).presence || "group"

    def page_at(path)
      page = ::Page.find_by_path(path.to_s.sub(%r{\Ahttps?://[^/]+}i, "").strip, false)
      page unless page.is_a?(::FileNotFoundPage)
    rescue ::Page::MissingRootPageError
      nil
    end

    def make_special(row)
      group = row.choice == SetupGroups::NEW ? group!(row.name) : RadiantReader::Group.find(row.choice)
      ::Radiant::Config[SetupGroups.key(row.kind)] = group.id.to_s
      row.choice == SetupGroups::NEW
    end

    def group!(name, parent: nil, description: nil)
      RadiantReader::Group.new(name:, description:).tap do |group|
        group.parent = parent if parent
        group.save!
      end
    end

    # A subscription can include a group once it has a levy, even of 0. New
    # ones share the accounts of those there.
    def levy!(group, row)
      usual = SubscriptionGroupRecord.where.not(group_id: group.id).order(:id).first
      code = row["code"].presence || usual&.current_account_code || SetupGuide::NO_CODE
      SubscriptionGroupRecord.create!(group_id: group.id, annual_levy: (chosen_by_members? && @guide.price(row["levy"])) || 0, active: true,
                                      current_account_code: code, **(usual&.current_account_code == code ? others(usual) : {}))
    end

    def others(usual) = usual.attributes.symbolize_keys.slice(:advance_account_code, :admin_current_account_code, :admin_advance_account_code)

    # The group's home page: the one chosen, or one of its new ones.
    def home_page(group, row, publish, i)
      return page_at(row["path"]) if row["home"] == "use"
      return unless row["home"] == "make"

      open = page!(group.name, heading_page(i, publish), public_words(row["description"].presence || gt("groups.page_words", name: group.name), group), publish)
      area = area!(open, group, gt("groups.area_title", name: group.name), publish)
      private_home?(i) ? area : open
    end

    # The members group's pages, giving the one that's its home page.
    def members_pages(publish)
      open = members_page_to_use || page!(members_name, ::Page.root, "#{public_words(gt("groups.members_page_words"))}\n#{LIST}", publish)
      return open if open.restricted?

      area = open.children.find_by(slug: AREA) || area!(open, members, area_title, publish)
      @guide["members_home"] == "private" ? area : open
    end

    def area_title = gt("groups.members_area")

    # A page only the group can open.
    def area!(open, group, title, publish)
      page!(title, open, paragraph(gt("groups.area_words", name: group.name)), publish, slug: AREA).tap { _1.groups << group }
    end

    # A public page's words, with a link to the private one for those in the
    # group, and for others how to join. The members group needn't be named.
    # A member adds a group to their subscription if they pay on the
    # website; otherwise staff add them.
    def public_words(words, group = nil)
      which = %( group="#{group.id}") if group
      login = "/#{::Radiant::Config["reader.preferences_path"].presence || "account"}/login"
      join = gt("groups.join_or_log_in", join: link("/become-a-member/", gt("groups.join")), log_in: link(login, gt("groups.log_in")))
      joining = "<p>#{join}</p>"
      if group
        add = chosen_by_members? ? link("/subscriptions/modify", gt("groups.add_group", name: group.name)) : ERB::Util.h(gt("groups.ask_to_add", name: group.name))
        joining = "<r:if_member>\n#{[(levy_words(group) if @guide.paid?), "<p>#{add}</p>"].compact.join("\n")}\n</r:if_member>\n" \
                  "<r:unless_member>\n#{[(costs(group) if @guide.paid?), joining].compact.join("\n")}\n</r:unless_member>"
      end
      [paragraph(words),
       "<r:if_member#{which}>", %(<p><r:find path="#{AREA}/"><r:link>#{ERB::Util.h(gt("groups.go_to_area"))}</r:link></r:find></p>), "</r:if_member>",
       "<r:unless_member#{which}>", joining, "</r:unless_member>"].compact.join("\n")
    end

    # What the group costs a member, and what it costs to join from outside:
    # the level, what's added to every membership, then the levy. They're
    # tags, so the page keeps up with the prices.
    def levy_words(group)
      words = gt("groups.page_cost", name: ERB::Util.h(group.name), amount: "<r:levy />")
      %(<r:group id="#{group.id}"><r:if_levy><p>#{words}</p></r:if_levy></r:group>)
    end

    def costs(group)
      item = "<li><r:name />: <r:price /></li>"
      levels = "<r:membership_levels:each>#{item}</r:membership_levels:each>"
      levels = "<li>#{gt("groups.page_levels")}\n<ul>#{levels}</ul></li>" if @guide.offered.size + @guide.rows.size > 1
      ["<p>#{gt("groups.page_costs", name: ERB::Util.h(group.name))}</p>", "<ul>", levels, "<r:membership_charges:each>#{item}</r:membership_charges:each>",
       %(<r:group id="#{group.id}"><r:if_levy><li>#{gt("groups.page_levy", name: "<r:name />", amount: "<r:levy />")}</li></r:if_levy></r:group>), "</ul>"].join("\n")
    end

    def paragraph(words) = "<p>#{ERB::Util.h(words)}</p>"
    def link(address, words) = %(<a href="#{address}">#{ERB::Util.h(words)}</a>)

    # Where the kinds' pages go: the members group's public page, or the top
    # of the site when there's none.
    def public_top
      page = members&.homepage || members_page_to_use or return
      [page, *page.ancestors].find { _1.parent_id && !_1.restricted? } || ::Page.root
    end

    # The page a kind's new pages go below. A kind the site has already may
    # have its page at the top of the site.
    def kind_page(i)
      at_top = page_at("/#{slug(word(i))}/") if heading(i)
      public_top&.children&.find_by(slug: slug(word(i))) || (at_top unless at_top&.restricted?)
    end

    def heading_page(i, publish) = kind_page(i) || page!(word(i), public_top, LIST, publish)

    def page!(title, parent, body, publish, slug: slug(title))
      page = ::Page.new_with_defaults
      page.assign_attributes(title:, breadcrumb: title.first(160), slug:, parent:, status: ::Status[publish ? :published : :draft])
      part = page.parts.find { _1.name == "body" } || page.parts.build(name: "body")
      part.content = body
      page.save!
      page
    end

    # The roles setting, with the new roles on lines of their own. The
    # secretary's has the secretaries group, so whoever has the role joins it.
    def roles_setting
      now = organisation[:group_roles].to_s.strip.lines.map(&:strip)
      secretaries = set_group("secretary")
      lines = roles_to_add.map { |role| role == "secretary" && secretaries ? "secretary = #{secretaries.id}" : role }
      [*now, *lines].join("\n")
    end
  end
end
