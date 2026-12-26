module RadiantMembershipManager
  # The guided setup's groups (SetupGuide; Dean, 27 December 2026): one or
  # more kinds, such as Branches and Interest groups, each a heading below
  # the members group with its groups below it. A group can have a home page
  # (one there is, or one made here), a levy, friends and officers.
  #
  # What's there stays as it is: a kind can add to a heading there already,
  # and a page that's chosen keeps its own access. New pages go below the
  # members group's home page, by their kind, but for those everyone can see:
  # a page is only as open as the ones above it.
  class SetupGuideGroups
    QUESTIONS = %w[word names cards about another].freeze
    ROW = %w[name description home path see levy code].freeze
    WORDS = ["Branches", "Regions", "Teams", "Interest groups"].freeze
    OTHER = "other".freeze
    ROLES = %w[secretary president treasurer newsletter_editor].freeze
    # The groups every organisation with members needs.
    SPECIAL = %w[members past_members non_renewed_members resigned].freeze
    # Links to the pages below a page.
    LIST = "<ul>\n<r:children:each>\n<li><r:link /></li>\n</r:children:each>\n</ul>".freeze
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

    # The new pages above the groups' own, as [title, who can see it], with
    # the members group's home page first.
    def pages_above
      found = []
      return found if pages_to_make.empty?

      found << [members_name, "members"] unless members_page
      kinds.each_index do |i|
        rows(i).select { _1["home"] == "make" }.map { open?(_1) }.uniq.each { |open| found << [word(i), open ? "everyone" : "members"] unless kind_page(i, open) }
      end
      found
    end

    # The members group's home page. One at /members/ will do when it hasn't
    # one, and becomes it.
    def members_page = members&.homepage || page_at("/#{slug(members_name)}/")
    def members_page_to_use = (members_page if pages_to_make.any? && members_page && members&.homepage.nil?)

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
      above = pages_above.size
      made = made.with(pages: above)
      if pages_to_make.any?
        page = members_page || page!(members_name, ::Page.root, "<p>#{ERB::Util.h(gt("groups.members_page_words"))}</p>\n#{LIST}", publish).tap { _1.groups << members }
        members.update!(homepage: page) unless members.homepage
      end
      kinds.each_index do |i|
        top = heading(i)&.first || group!(word(i), parent: members).tap { made = made.with(groups: made.groups + 1) }
        rows(i).each do |row|
          group = group!(row["name"], parent: top, description: row["description"].presence)
          levy!(group, row)
          RadiantReader::Group.create!(name: I18n.t("radiant_membership_manager.friends.group_name", group: group.name), parent: group, friends: true) if friends?(i)
          made = made.with(groups: made.groups + 1)
          next unless (home = home_page(group, row, publish, i))

          group.update!(homepage: home)
          made = made.with(pages: made.pages + 1) if row["home"] == "make"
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
      when "about" then { "main" => text["main"], "friends" => text["friends"], "officers" => text["officers"], "roles" => [*ROLES, OTHER] & Array(posted["roles"]).map(&:to_s),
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

      top = kind_page(i, open?(row))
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

    def open?(row) = row["see"] == "everyone"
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

    # The group's page: the one chosen, or a new one below its kind's.
    def home_page(group, row, publish, i)
      return page_at(row["path"]) if row["home"] == "use"
      return unless row["home"] == "make"

      body = "<p>#{ERB::Util.h(row["description"].presence || gt("groups.page_words", name: group.name))}</p>"
      page!(group.name, heading_page(i, open?(row), publish), body, publish).tap { |page| page.groups << group unless open?(row) }
    end

    # The page a kind's new pages go below: under the members' page, or at the
    # top of the site for those everyone can see. A kind the site has already
    # may have its page at the top for both.
    def kind_page(i, open)
      top = open ? ::Page.root : members_page
      top&.children&.find_by(slug: slug(word(i))) || (page_at("/#{slug(word(i))}/") if heading(i))
    end

    def heading_page(i, open, publish)
      kind_page(i, open) || page!(word(i), open ? ::Page.root : members_page, LIST, publish)
    end

    def page!(title, parent, body, publish)
      page = ::Page.new_with_defaults
      page.assign_attributes(title:, breadcrumb: title.first(160), slug: slug(title), parent:, status: ::Status[publish ? :published : :draft])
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
