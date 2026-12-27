module RadiantMembershipManager
  # The guided setup's groups (SetupGuide; Dean, 27 December 2026): one or
  # more kinds, such as Branches and Interest groups, each a heading below
  # the members group with its groups below it. A group can have a home page
  # (one there is, or one made here), a levy, friends and officers.
  #
  # The kinds the site has come first, with their groups, to change or add to
  # (Dean, 27 December 2026). None is ever removed. For each, only what's
  # changed is saved, by the group's id. A page that's chosen keeps its access.
  #
  # New pages come in twos: a public one that says what the group is, and a
  # private one below it for its members. Either can be the group's home
  # page. The members group has the same, with the groups' pages below its
  # public one, by their kind.
  class SetupGuideGroups
    QUESTIONS = %w[word names cards about another].freeze
    ROW = %w[name description home path same area levy code].freeze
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
    # In place of a heading's id, for the groups directly below the members group.
    DIRECT = "direct".freeze

    # A group that would be let into the private pages of a home page it
    # shares: those pages, and whether they're still to be made. None if it's
    # let in already, and only the public page's link to them is to be shown.
    Opening = Data.define(:row, :titles, :shared) do
      def link_only? = titles.empty?
    end

    # The groups kept out of a members' area they could share, as
    # "group:home page", so they aren't offered it each time (Dean, 27
    # December 2026). One that moves to another home page is offered that.
    KEPT_OUT = "membership.setup.kept_out".freeze

    # The groups made, the pages made for them, and the groups changed.
    Made = Data.define(:groups, :pages, :changed)

    def initialize(guide) = @guide = guide

    # Whether the site has groups of its own already.
    def there? = existing.any?

    # Each kind's answers: those the site has, then new ones. With none there,
    # the first is asked about from the start. Each after it is there when the
    # one before says there's another.
    def kinds = @kinds ||= there? || @guide["has_groups"] == "yes" ? [*existing.map { |now| with_changes(now) }, *new_kinds] : []

    def there_already?(i) = i < existing.size
    def questions = kinds.each_index.flat_map { |i| asked_of(i).map { "#{_1}-#{i}" } }
    def starts?(question) = (split = self.class.split(question)) && split.first == (there_already?(split.last) ? "names" : "word")
    def ends?(question) = there? && self.class.split(question)&.first == "about"

    # Whether another kind can be added to the list of them.
    def room? = kinds.size - existing.size < MOST_KINDS && (kinds.empty? || word(kinds.size - 1).present?)

    # The officers the site has already, as the setting names them.
    def officers_there = organisation.group_roles.keys

    # Puts a question's answers in with the rest of its kind's.
    def merge(question, posted)
      base, i = self.class.split(question)
      return with_new_names(i, base, posted) unless there_already?(i)

      heading = existing[i]["heading"]
      changed = saved_change(heading).merge(changes(base, posted, existing[i], kinds[i]))
      [*saved_kinds.reject { _1["heading"] == heading }, changed.merge("heading" => heading)]
    end

    # The saved kinds with another new one, or without one of them.
    def with_another
      new = new_kinds.map(&:dup)
      new.last["another"] = "yes" if new.any?
      [*saved_kinds.select { _1["heading"] }, *new, { "another" => "no" }]
    end

    def without(i)
      new = new_kinds.map(&:dup)
      new.delete_at(i - existing.size) if i >= existing.size
      new.last["another"] = "no" if new.any?
      [*saved_kinds.select { _1["heading"] }, *new]
    end

    def self.split(question)
      base, i = question.to_s.split("-", 2)
      [base, i.to_i] if QUESTIONS.include?(base) && i.to_s.match?(/\A\d{1,2}\z/)
    end

    # What a kind is called, in the plural, and one of them.
    def word(i) = (kinds.dig(i, "word") == OTHER ? kinds.dig(i, "own") : kinds.dig(i, "word")).to_s
    def one(i) = direct?(i) ? gt("groups.direct_one") : in_a_sentence(word(i).singularize)
    def many(i) = in_a_sentence(word(i))

    # A group directly below the members group, with a levy, has no kind.
    def direct?(i) = kinds.dig(i, "heading") == DIRECT

    # Its groups: the site's, each with its id, then new ones.
    def rows(i)
      typed = Array(kinds.dig(i, "rows"))
      typed.any? || there_already?(i) ? typed : [{}, {}]
    end

    def new_rows(i) = rows(i).reject { _1["id"] }
    def group(row) = (existing_groups[row["id"]] if row["id"])
    # Only a group with none below it has a levy.
    def levied?(row) = row["id"].nil? || !parents.include?(row["id"])

    # The group the site has for a kind, which its groups are below.
    def heading(i) = (direct?(i) ? members : existing_groups[kinds.dig(i, "heading")] if there_already?(i))

    # What would change about a group that's there, as field => its new
    # value. A home page's is where it would be: a page's address, "make",
    # or "same" and a group's name; or nil for none.
    def row_changes(row)
      now = group(row) or return {}
      there = existing_row(now)
      found = %w[name description].reject { row[_1] == there[_1] }.to_h { [_1, row[_1]] }
      found["home"] = home_words(row) if home_changes?(row, now)
      if chosen_by_members? && levied?(row)
        levy = row["levy"].blank? ? (0 if levies[now.id]) : @guide.price(row["levy"])
        found["levy"] = levy if levy && levy != levies[now.id]&.annual_levy
        found["code"] = row["code"] if @guide.asks_codes? && row["code"].present? && row["code"] != there["code"]
      end
      found
    end

    def changed_rows(i) = rows(i).select { row_changes(_1).any? }

    # The groups there that would be given friends.
    def friends_to_add(i) = (friends?(i) ? rows(i).select { |row| row["id"] && levied?(row) && !befriended.include?(row["id"]) } : [])

    def nothing_to_do?
      special_rows.empty? && settings.empty? && kinds.each_index.all? { |i| there_already?(i) && new_rows(i).empty? && changed_rows(i).empty? && friends_to_add(i).empty? && openings(i).empty? && keeping_out(i).empty? }
    end

    # The groups a group's home page can be the same as, as [name, value]:
    # all of those named so far but itself.
    def others_than(row) = everyone.reject { _1.equal?(row) || _1["name"].blank? }.map { [_1["name"], reference(_1)] }

    # The row whose page a row's home page is: its own, or the one it's the
    # same as, however many steps away. Nil if it leads nowhere.
    def page_row(row, seen = [])
      return row unless row["home"] == "same"
      return if seen.any? { _1.equal?(row) }

      other = everyone.find { reference(_1) == row["same"] }
      other && page_row(other, [*seen, row])
    end

    # The groups that have to share their officers, as each one's name and the
    # other's: a home page's fields name them.
    def sharing(i)
      rows(i).filter_map do |row|
        next unless row["id"].nil? || row_changes(row).key?("home")

        other = page_row(row)["name"] if row["home"] == "same" && page_row(row)
        other ||= everyone.find { |o| !o.equal?(row) && o["home"] == "use" && page_id(o) && page_id(o) == page_id(row) }&.dig("name") if row["home"] == "use"
        [row["name"], other] if other
      end
    end

    # The groups that share a home page, and would be let into its private
    # pages as the others are (Dean, 27 December 2026). One that shares it
    # already is offered it too, and any can be left out on its card.
    def openings(i) = rows(i).reject { _1["area"] == "no" }.filter_map { opening(_1) }

    # Those newly left out, which is remembered.
    def keeping_out(i)
      rows(i).select { _1["area"] == "no" }.filter_map { opening(_1) }.reject { |o| group(o.row) && !row_changes(o.row).key?("home") && kept_out?(group(o.row)) }
    end

    def opening(row)
      final = page_row(row) or return
      return (Opening.new(row:, titles: [gt("groups.area_title", name: final["name"])], shared: final["name"]) unless final.equal?(row)) if final["home"] == "make"

      home = ::Page.find_by(id: page_id(final)) or return
      partners = everyone.select { |o| o["id"] && !o.equal?(row) && (f = page_row(o)) && page_id(f) == home.id }
      shut = private_pages(home, partners.map { _1["id"] }).reject { row["id"] && _1.group_ids.include?(row["id"]) }
      return if shut.empty? && !(row["id"] && link_shut?(home, partners.map { _1["id"] }, row["id"]))

      Opening.new(row:, titles: shut.map(&:title), shared: home.title)
    end

    # The groups whose home page is changing, which name their officers on it.
    def moving(i) = rows(i).select { |row| group(row)&.homepage_id && row_changes(row).key?("home") && row["home"] != "none" }.map { _1["name"] }

    # The groups whose own members couldn't open the page chosen for them.
    def shut_out(i)
      rows(i).filter_map do |row|
        next unless row["id"].nil? || row_changes(row).key?("home")

        final = page_row(row)
        next if opening(row)&.titles&.any? && row["area"] != "no"

        page = page_at(final["path"]) if final && final["home"] == "use"
        next unless page

        [row["name"], page.title] unless RadiantReader::Permissions.page_visible?(page.group_chain, [row["id"], *group(row)&.ancestor_ids, members&.id].compact)
      end
    end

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
    def without_pages(i)
      return [] unless roles(i).any? || (there_already?(i) && officers_there.any?)

      (there_already?(i) && roles(i).empty? ? new_rows(i) : rows(i)).select { ["", "none"].include?(_1["home"].to_s) }.map { _1["name"] }
    end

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
      found + kinds.each_index.select { asks_home?(_1) && !direct?(_1) && !kind_page(_1) }.map { [:public, word(_1)] }
    end

    # The special groups to make or use, as setting => group's name.
    def special
      return {} if members

      wanted = SPECIAL
      wanted += ["secretary"] if secretaries?
      choices = SetupGroups.rows.index_by(&:kind)
      wanted.reject { choices[_1].group }.to_h { [_1, choices[_1]] }
    end

    def secretary_to_make = (SetupGroups.rows.find { _1.kind == "secretary" } if members && secretaries? && !set_group("secretary"))
    def special_rows = [*special.values, *secretary_to_make]

    # The group a member's levy is shown for, beside the prices.
    def example_levy
      row = rows(0).find { levied?(_1) } if chosen_by_members? && kinds.any?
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
      new["membership.features.group_friends?"] = "true" if kinds.each_index.any? { |i| friends_to_add(i).any? || (friends?(i) && new_rows(i).any?) }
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
      made = Made.new(groups: 0, pages: 0, changed: 0)
      places = kinds.each_index.to_h { |i| [i, heading(i)] }
      to_change = kinds.each_index.flat_map { changed_rows(_1) }.map { [_1, row_changes(_1)] }
      to_open = kinds.each_index.flat_map { openings(_1) }.map(&:row)
      to_keep_out = kinds.each_index.flat_map { keeping_out(_1) }.map(&:row)
      special_rows.each { |row| made = made.with(groups: made.groups + 1) if make_special(row) }
      @members = nil
      made = made.with(pages: pages_above.count { |what, _| %i[public private].include?(what) })
      members.update!(homepage: members_pages(publish)) if makes_members_pages?
      groups = {}
      kinds.each_index do |i|
        top = places[i] || (direct?(i) ? members : nil) || group!(word(i), parent: members).tap { made = made.with(groups: made.groups + 1) }
        add_friends = friends_to_add(i)
        rows(i).each do |row|
          if (group = group(row))
            _, new = to_change.find { |changed, _| changed.equal?(row) }
            change!(group, row, new) if new
          else
            group = group!(row["name"], parent: top, description: row["description"].presence)
            levy!(group, row)
            made = made.with(groups: made.groups + 1)
          end
          groups[reference(row)] = group
          befriend!(group) if row["id"] ? add_friends.include?(row) : friends?(i)
          next if row["home"] == "same" || (row["id"] && !new&.key?("home"))

          group.update!(homepage: home_page(group, row, publish, i))
          made = made.with(pages: made.pages + 2) if row["home"] == "make"
        end
      end
      # Then those that share a home page, now that every page is there.
      kinds.each_index { |i| rows(i).each { |row| share_page!(row, groups) if row["home"] == "same" && (row["id"].nil? || to_change.any? { |r, new| r.equal?(row) && new.key?("home") }) } }
      to_open.each { |row| open_private_pages!(groups.fetch(reference(row)), groups.values) }
      keep_out!(to_keep_out.map { groups.fetch(reference(_1)) }, to_open.map { groups.fetch(reference(_1)) })
      opened = (to_open + to_keep_out).count { |row| row["id"] && to_change.none? { |changed, _| changed.equal?(row) } }
      made.with(changed: to_change.size + opened)
    end

    private

    # A kind that's there has its name. The list of kinds is where another is
    # added, once there is one.
    def asked_of(i) = QUESTIONS - (there_already?(i) ? %w[word another] : there? ? %w[another] : [])

    # The kinds the site has, as answers: each heading below the members
    # group, then the groups directly below it that members can choose.
    def existing
      @existing ||= begin
        below = members ? members.children.where(friends: false).to_a : []
        direct, headings = below.partition { levies.key?(_1.id) }
        found = headings.map { |heading| existing_kind(heading.id, heading.name, heading.children.where(friends: false).to_a) }
        found << existing_kind(DIRECT, gt("groups.direct"), direct) if direct.any?
        found
      end
    end

    def existing_kind(heading, word, groups)
      existing_groups[heading] = RadiantReader::Group.find(heading) unless heading == DIRECT
      groups.each { existing_groups[_1.id] = _1 }
      named = organisation.group_roles.keys
      can = groups.reject { parents.include?(_1.id) }
      { "heading" => heading, "word" => word, "rows" => groups.map { existing_row(_1) }, "main" => "no",
        "friends" => (can.any? && can.all? { befriended.include?(_1.id) } ? "yes" : "no"), "officers" => (named.any? ? "yes" : "no"), "roles" => [], "own_roles" => "" }
    end

    def existing_row(group) = (@existing_rows ||= {})[group.id] ||= row_for(group)

    def row_for(group)
      levy = levies[group.id]
      { "id" => group.id, "name" => group.name.to_s, "description" => group.description.to_s, "home" => (group.homepage ? "use" : "none"),
        "path" => group.homepage&.path.to_s, "same" => "", "area" => (kept_out?(group) ? "no" : "yes"), "levy" => (levy ? format("%.2f", levy.annual_levy) : ""), "code" => levy&.current_account_code.to_s }
    end

    def existing_groups = @existing_groups ||= {}
    def levies = @levies ||= SubscriptionGroupRecord.all.index_by(&:group_id)
    # The ids of the groups with others below them, and of those with friends.
    def parents = @parents ||= RadiantReader::Group.where(friends: false).filter_map(&:parent_id).to_set
    def befriended = @befriended ||= RadiantReader::Group.where(friends: true).filter_map(&:parent_id).to_set

    def saved_kinds = Array(@guide["group_kinds"])
    def saved_change(heading) = saved_kinds.find { _1["heading"] == heading } || {}

    def new_kinds
      saved = saved_kinds.reject { _1["heading"] }
      return [] if there? && saved.empty?

      count = saved.take(MOST_KINDS - 1).take_while { _1["another"] == "yes" }.size + 1
      Array.new(count) { |i| saved[i] || {} }
    end

    # A kind that's there, with what's been changed or added.
    def with_changes(now)
      saved = saved_change(now["heading"])
      changed, added = Array(saved["rows"]).partition { _1["id"] }
      rows = now["rows"].map { |row| row.merge(changed.find { _1["id"] == row["id"] } || {}) }
      now.merge(saved).merge("rows" => rows + added, "word" => now["word"])
    end

    # A new kind's answers. The saved ones are in order, so any it skips
    # are left blank.
    def with_new_names(i, base, posted)
      new = saved_kinds.reject { _1["heading"] }.map(&:dup)
      at = i - existing.size
      (new.size..at).each { new << {} }
      was = Array(new[at]["rows"])
      new[at] = new[at].merge(given(base, posted, new[at]))
      renamed([*saved_kinds.select { _1["heading"] }, *new], was, Array(new[at]["rows"]))
    end

    # What's changed about a kind that's there.
    def changes(base, posted, there, now)
      return given(base, posted, now).slice(*%w[main friends officers home_page].select { posted.key?(_1) }, *(%w[roles own_roles] if posted.key?("officers"))) if base == "about"

      rows = posted["rows"].respond_to?(:values) ? posted["rows"].values : Array(posted["rows"])
      old, new = rows.partition { _1["id"].present? }
      kept = there["rows"].filter_map do |row|
        given = old.find { _1["id"].to_s == row["id"].to_s }
        changed = now["rows"].find { _1["id"] == row["id"] }.merge(given ? ROW.select { |f| given.key?(f) }.to_h { |f| [f, given[f].to_s.strip] } : {})
        changed = changed.reject { |field, value| same_value?(field, value, row[field]) }
        changed.merge("id" => row["id"]) if changed.any?
      end
      { "rows" => kept + typed_rows(new, now["rows"].reject { _1["id"] }) }
    end

    def same_value?(field, value, there)
      return true if value == there

      case field
      when "levy" then @guide.price(value) && @guide.price(value) == @guide.price(there)
      when "path" then value.present? && page_at(value) && page_at(value) == page_at(there)
      end
    end

    # A new group's name stands for it until it's made, so one that's renamed
    # keeps those whose home page is the same as its.
    def renamed(kinds, was, now)
      new = was.zip(now).filter_map { |old, row| ["name:#{old["name"]}", "name:#{row["name"]}"] if row && old["name"].present? && old["name"] != row["name"] }.to_h
      return kinds if new.empty?

      kinds.map { |kind| kind.merge("rows" => Array(kind["rows"]).map { |row| row["same"].present? ? row.merge("same" => new.fetch(row["same"], row["same"])) : row }) }
    end

    def everyone = @everyone ||= kinds.each_index.flat_map { rows(_1) }
    def reference(row) = row["id"] ? "id:#{row["id"]}" : "name:#{row["name"]}"
    def page_id(row) = (((@page_ids ||= {})[row["path"]] ||= page_at(row["path"])&.id) if row["home"] == "use")

    def home_changes?(row, now)
      final = page_row(row) or return true
      case final["home"].to_s
      when "make" then true
      when "use" then page_id(final) != now.homepage_id
      else !now.homepage_id.nil?
      end
    end

    def home_words(row)
      case row["home"]
      when "make" then "make"
      when "use" then page_at(row["path"])&.path || row["path"]
      when "same" then ["same", page_row(row)&.dig("name")]
      end
    end

    def change!(group, row, new)
      old = group.name
      group.update!(name: row["name"], description: row["description"].presence) if new.key?("name") || new.key?("description")
      if new.key?("name")
        group_words = ->(name) { I18n.t("radiant_membership_manager.friends.group_name", group: name) }
        group.children.where(friends: true, name: group_words[old]).each { _1.update!(name: group_words[group.name]) }
      end
      return unless new.key?("levy") || new.key?("code")

      levy = levies[group.id]
      return levy!(group, row) unless levy

      levy.update!({ annual_levy: new["levy"], current_account_code: new["code"] }.compact)
    end

    def kept_out = @kept_out ||= ::Radiant::Config[KEPT_OUT].to_s.split(",")
    def kept_out?(group) = kept_out.include?(home_of(group))
    def home_of(group) = "#{group.id}:#{group.homepage_id}"

    # Forgets those let in since, moved to another home page or deleted.
    def keep_out!(groups, let_in)
      now = kept_out | groups.map { home_of(_1.reload) }
      now -= let_in.map { home_of(_1.reload) }
      now &= RadiantReader::Group.where(id: now.map(&:to_i)).map { home_of(_1) }
      ::Radiant::Config[KEPT_OUT] = now.join(",") unless now == kept_out
    end

    def share_page!(row, groups)
      groups.fetch(reference(row)).update!(homepage: groups.fetch(reference(page_row(row))).reload.homepage)
    end

    # A home page and the members' area below it, where they're for one of
    # the groups. A page that's for others only isn't one of these.
    def private_pages(home, ids) = [home, home.children.find_by(slug: AREA)].compact.select { _1.group_ids.intersect?(ids) }

    # The pages that may link to them: the home page, and the public one
    # above it if it's the members' area itself.
    def linking_pages(home) = [home, (home.parent if home.slug == AREA)].compact

    def link_shut?(home, ids, id)
      private_pages(home, ids).any? && linking_pages(home).any? { |page| page.parts.any? { |part| also_for(part.content, ids, id) != part.content.to_s } }
    end

    # Lets a group into the private pages of the home page it shares, and
    # shows it the links to them.
    def open_private_pages!(group, groups)
      home = group.reload.homepage
      ids = groups.map(&:reload).select { _1.homepage_id == home.id && _1 != group }.map(&:id)
      pages = private_pages(home, ids)
      return if pages.empty?

      pages.each { |page| page.groups << group unless page.group_ids.include?(group.id) }
      linking_pages(home).flat_map(&:parts).each do |part|
        content = also_for(part.content, ids, group.id)
        part.update!(content:) if content != part.content.to_s
      end
    end

    # A page's words, with a group added to the r:if_member and
    # r:unless_member tags that are for one it shares with. Nothing else
    # about them changes.
    def also_for(content, ids, id)
      with = RadiantReader::Group.where(id: ids).flat_map { [_1.id.to_s, _1.name.to_s] }
      own = [id.to_s, RadiantReader::Group.find_by(id:)&.name.to_s]
      content.to_s.gsub(/(<r:(?:if|unless)_member\s[^>]*?\bgroup=)(["'])(.*?)\2/m) do |tag|
        start, quote, value = $1, $2, $3
        named = with.include?(value) ? [value] : value.split(",").map(&:strip)
        next tag if !named.intersect?(with) || named.intersect?(own)

        "#{start}#{quote}#{value}, #{id}#{quote}"
      end
    end

    def befriend!(group) = RadiantReader::Group.create!(name: I18n.t("radiant_membership_manager.friends.group_name", group: group.name), parent: group, friends: true)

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
      return [gt("problems.word_there", word: word(i))] if existing.any? { _1["word"].casecmp?(word(i)) }
      return [gt("problems.word_twice", word: word(i))] if kinds.take(i).each_index.any? { word(_1).casecmp?(word(i)) }

      there = RadiantReader::Group.all.find { _1.name.to_s.casecmp?(word(i)) }
      return [gt("problems.word_levy", word: word(i))] if there && levies.key?(there.id)
      return [gt("problems.word_taken", word: word(i))] if there
      return [gt("problems.word_taken", word: word(i))] if special_names.any? { _1.casecmp?(word(i)) }

      []
    end

    def names_problems(i)
      names = rows(i).map { _1["name"].to_s }
      return [gt("problems.group_names", one: one(i))] if names.any?(&:blank?)

      there = RadiantReader::Group.where.not(id: existing_groups.keys).pluck(:name).map(&:to_s) + special_names
      found = names.select { |name| there.any? { _1.casecmp?(name) } }.uniq(&:downcase).map { gt("problems.group_there", name: _1) }
      others = kinds.each_index.flat_map { |k| [word(k), *(rows(k).map { _1["name"].to_s } if k <= i || there_already?(k))] }.map(&:downcase).tally
      found + names.uniq(&:downcase).select { others[_1.downcase] > 1 }.map { gt("problems.group_twice", name: _1) }
    end

    def cards_problems(i)
      found = names_problems(i)
      return found if found.any?

      rows(i).each do |row|
        found << gt("problems.home", name: row["name"]) unless ["", "none", "make", "use", "same"].include?(row["home"].to_s)
        found << gt("problems.same", name: row["name"]) if row["home"] == "same" && [nil, "", "none"].include?(page_row(row)&.dig("home"))
        found << gt("problems.levy", name: row["name"]) if chosen_by_members? && row["levy"].present? && @guide.price(row["levy"]).nil?
        found << gt("problems.group_code", name: row["name"]) if chosen_by_members? && @guide.asks_codes? && row["code"].blank? && (row["id"].nil? || row["levy"].present?)
        found.concat(chosen_page_problems(row)) if row["home"] == "use" && !(group(row)&.homepage && row["path"] == group(row).homepage.path)
        found.concat(new_page_problems(row, i)) if row["home"] == "make"
      end
      found + shared_addresses(i)
    end

    def chosen_page_problems(row)
      return [gt("problems.which_page", name: row["name"])] if row["path"].blank?

      page_at(row["path"]) ? [] : [gt("problems.no_page_there", name: row["name"], path: row["path"])]
    end

    def new_page_problems(row, i)
      return [gt("problems.no_root")] unless ::Page.root

      top = kind_page(i)
      top && top.children.exists?(slug: slug(row["name"])) ? [gt("problems.page_there", name: row["name"], path: "#{top.path}#{slug(row["name"])}/")] : []
    end

    def shared_addresses(i)
      slugs = rows(i).select { _1["home"] == "make" }.map { slug(_1["name"]) }.tally.select { _2 > 1 }.keys
      slugs.map { gt("problems.slug_twice", slug: _1) }
    end

    def about_problems(i)
      kind = kinds[i]
      asked = %w[friends officers]
      asked.unshift("main") if asks_main?(i)
      return [gt("problems.answer_all")] unless asked.all? { %w[yes no].include?(kind[_1]) }

      # A site with officers already needn't add any.
      return [] unless kind["officers"] == "yes" && !(there_already?(i) && organisation.group_roles.any? && Array(kind["roles"]).empty?)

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
      levels = "<li>#{gt("groups.page_levels")}\n<ul>#{levels}</ul></li>" if @guide.rows.size > 1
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
      return public_top if direct?(i)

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
