require "rails/test_helper"
require_relative "../support/admin_pages"
require_relative "../support/member_pages"

module RadiantMembershipManager
  # Special cases (SpecialCase): the page, the wizard, the boxes on a
  # reader's page, what they make free, and the old codes becoming them.
  class SpecialCasesTest < ActionDispatch::IntegrationTest
    include AdminPages
    include MemberPages

    PATH = "/admin/readers/special_cases"

    setup do
      travel_to Date.new(2026, 6, 15)
      Page.create!(title: "Home", slug: "/", breadcrumb: "Home", status_id: Status[:published].id)
      nzffa_pricing
      LevelRecord.where(key: %w[0-10 11-40 41-plus admin]).update_all(waived_for_life_members: true)
      settings("membership.name" => "Example Growers", "membership.main_group_label" => "main branch")
      admin_sign_in
    end

    # Answers the page shown, as a browser would, with a button pressed.
    def answer(go = "next", changes = {}) = submit_form("#guide_form", changes.merge("go" => go))
    def quote(reader, year: 2027, **choices)
      dates = Term.year(year)
      Pricing.new.quote(reader, MemberSubscriptions::Form.new(begins_on: dates.begins_on, expires_on: dates.expires_on,
                                                              choices: { level: "0-10", main_group: @waikato.id, groups: [], magazine: Magazine::Choice.new(tier: "new_zealand", copies: 1), **choices }))
    end
    def charged(draft) = draft.lines.reject { _1.amount.zero? }.map(&:key)

    test "only administrators open it" do
      reset!
      admin_sign_in("editor", admin: false)
      get PATH
      assert_redirected_to "/admin/pages"
      post "#{PATH}/wizard", params: { go: "save", carried: "{}" }
      assert_redirected_to "/admin/pages"
      assert_equal 0, SpecialCase.count
    end

    test "a usual one goes straight to the list, and is saved" do
      get PATH
      assert_select "#no_special_cases"
      get "#{PATH}/wizard"
      assert_select "input[name='choose[]']", 7
      assert_select "label", /Life member of a main branch/
      answer "next", "choose[]" => "life"
      assert_response :success
      assert_select "h1", "Check before you save"
      assert_select "table.answers td", /The base subscription, the main branch's levy, and the magazine/
      assert_select "table.answers td", /As you are a life member of Example Growers/
      assert_equal 0, SpecialCase.count, "nothing's saved yet"
      answer "save"
      assert_redirected_to PATH
      life = SpecialCase.sole
      assert_equal ["Life member", SpecialCase::FREE, true], [life.name, life.free, life.active]
      get "#{PATH}/wizard"
      assert_select "input[value=life]", 0, "it's there already"
      get PATH
      assert_select "#special_case_#{life.id} td", /0/
    end

    test "one of their own, a question at a time, going back and changing it from the list" do
      get "#{PATH}/wizard"
      answer
      assert_response :unprocessable_entity
      assert_select "#guide_problems", /Tick at least one/
      answer "next", "choose[]" => "own"
      assert_select "h1", "What is it called?"
      answer
      assert_select "#guide_problems", /Give it a name/
      answer "next", "answers[name]" => "Trustee <b>", "answers[description]" => "On the trust"
      assert_select "h1", "What is free for Trustee <b>?"
      assert_select "small", /The base subscription covers:/
      answer "next", "answers[free][]" => "free_magazine"
      assert_select "h1", "Does somebody else pay?"
      assert_select "#case_paid_by_self[checked]"
      answer
      answer "back", "answers[note]" => "Thank\r\nyou"
      answer "back"
      assert_select "#case_free_magazine[checked]"
      2.times { answer }
      assert_equal "Thank\nyou", css_select("#case_note").text.strip
      answer
      answer "next", "answers[detail]" => "yes"
      assert_select "#guide_problems", /Say what there is to fill in/
      answer "next", "answers[detail]" => "yes", "answers[detail_label]" => "Trust", "answers[print_detail]" => "1"
      assert_select "h1", "Check before you save"
      answer "change-0-name"
      answer "check", "answers[name]" => "Trustee"
      assert_select "h1", "Check before you save"
      answer "save"
      made = SpecialCase.sole
      assert_equal ["Trustee", "On the trust", ["free_magazine"], "Thank\nyou", "Trust", true],
                   [made.name, made.description, made.free, made.note, made.detail_label, made.print_detail]
    end

    test "names and codes are each used once, in the list and on the site" do
      SpecialCase.create!(name: "Trustee", code: "55")
      get "#{PATH}/wizard?code=55"
      answer "next", "answers[name]" => "trustee"
      assert_select "#guide_problems p", 2
      answer "next", "answers[name]" => "Other", "answers[code]" => "5 6"
      assert_select "#guide_problems", /can't have spaces/
      # Added by someone else before this is saved.
      get "#{PATH}/wizard"
      answer "next", "choose[]" => "life"
      SpecialCase.create!(name: "Life member")
      answer "save"
      assert_response :unprocessable_entity
      assert_select "#guide_problems", /already a special case called Life member/
      assert_equal 2, SpecialCase.count
    end

    test "changing one: how many it touches, and not over someone else's change" do
      life = SpecialCase.create!(name: "Life member", free_subscription: true)
      ReaderSpecialCase.create!(reader: @ann, special_case: life)
      get "#{PATH}/wizard?id=#{life.id}"
      assert_select "#case_name[value='Life member']"
      5.times { answer }
      assert_select ".effect", /One reader has this/
      form = css_select("#guide_form input[name=carried]").first["value"]
      answer "change-0-free"
      answer "next", "answers[free][]" => "free_magazine"
      3.times { answer }
      travel 1.minute
      answer "save"
      assert_equal ["free_magazine"], life.reload.free
      post "#{PATH}/wizard", params: { go: "save", carried: form }
      assert_response :unprocessable_entity
      assert_select "#guide_problems", /Someone has changed/
      assert_equal ["free_magazine"], life.reload.free
      get "#{PATH}/wizard?id=0"
      assert_redirected_to PATH
    end

    test "the wizard asks which charges are the base subscription when none are marked" do
      LevelRecord.update_all(waived_for_life_members: false)
      get "#{PATH}/wizard"
      answer "next", "choose[]" => "life"
      answer "change-0-free"
      assert_select "input[name='charges[]'][checked]", LevelRecord.where(active: true).count
      answer "next", "charges[]" => "0-10"
      3.times { answer }
      assert_select "td", /The base subscription covers: #{LevelRecord.find_by(key: "0-10").name}\./
      answer "save"
      assert_equal ["0-10"], LevelRecord.where(waived_for_life_members: true).pluck(:key)
      get "#{PATH}/wizard"
      answer "next", "choose[]" => "group_life"
      answer "change-0-free"
      assert_select "input[name='charges[]']", 0, "it's asked once"
    end

    test "answers that aren't the wizard's are refused or tidied" do
      ["[1]", "nonsense", '{"cases":[1,"x"],"question":"check"}', '{"cases":[{"name":"A","free":["admin"]}],"question":"free","at":99}'].each do |carried|
        post "#{PATH}/wizard", params: { go: "next", carried: }
        assert_includes [200, 303, 422], response.status, carried
      end
      assert_equal 0, SpecialCase.count
    end

    test "stopping, using again and deleting" do
      life = SpecialCase.create!(name: "Life member")
      tick = ReaderSpecialCase.create!(reader: @ann, special_case: life)
      post "#{PATH}/#{life.id}/offer", params: { active: "0" }
      refute life.reload.active
      get "/admin/readers/#{@ann.id}/edit"
      assert_select "#special_case_#{life.id}[checked]", 1, "Ann keeps it"
      get "/admin/readers/new"
      assert_select "#reader_special_cases", 0
      delete "#{PATH}/#{life.id}"
      assert SpecialCase.exists?(life.id), "Ann has it"
      assert_match(/can't be deleted/, flash[:error])
      tick.destroy!
      delete "#{PATH}/#{life.id}"
      refute SpecialCase.exists?(life.id)
    end

    test "ticking them on a reader, with a detail and a last day" do
      life = SpecialCase.create!(name: "Life member", free_subscription: true)
      order = SpecialCase.create!(name: "Order number", detail_label: "Their number")
      url = "/admin/readers/#{@ann.id}"
      get "#{url}/edit"
      assert_select "#reader_special_cases .special_case", 2
      assert_select "#reader_special_cases .note", /Free: the base subscription/
      put url, params: { reader: { notes: "x" }, special_cases: { life.id.to_s => { held: "0" }, order.id.to_s => { held: "1", detail: " PO 1 ", ends_on: "2026-12-31" } } }
      tick = @ann.reader_special_cases.sole
      assert_equal [order, "PO 1", Date.new(2026, 12, 31)], [tick.special_case, tick.detail, tick.ends_on]

      put url, params: { reader: { notes: "changed" }, special_cases: { life.id.to_s => { held: "1", ends_on: "2026-02-31" }, order.id.to_s => { held: "0" } } }
      assert_response :unprocessable_entity
      assert_select "#reader_special_cases .error", "Life member: the date isn't a real one"
      assert_equal ["x", [order]], [@ann.reload.notes, @ann.reader_special_cases.reload.map(&:special_case)], "nothing's saved"
      assert_select "#special_case_#{life.id}[checked]", 1, "what was ticked is still there"

      put url, params: { reader: { notes: "y" } }
      assert_equal 1, @ann.reader_special_cases.reload.size, "a form without them leaves them alone"
      put url, params: { reader: { notes: "y" }, special_cases: { order.id.to_s => { held: "0" } } }
      assert_empty @ann.reader_special_cases.reload
    end

    test "ticking one for a new reader" do
      life = SpecialCase.create!(name: "Life member")
      post "/admin/readers", params: { reader: { forename: "Di", surname: "Hall", email: "di@example.nz", password: "Pinewood7", password_confirmation: "Pinewood7" },
                                       special_cases: { life.id.to_s => { held: "1", ends_on: "" } } }
      di = RadiantReader::Reader.find_by!(email: "di@example.nz")
      assert_equal [life], di.special_cases_on
      di.destroy!
      assert_equal 0, ReaderSpecialCase.count
    end

    test "each makes its own part free, until its last day" do
      everything = charged(quote(@ann))
      levy, magazine = "group-#{@waikato.id}", everything.find { _1.start_with?("magazine") }
      base = %w[0-10 admin] & everything
      assert_equal [levy, magazine, *base].sort, everything.sort
      free = ->(attributes, **choices) do
        ReaderSpecialCase.delete_all
        ReaderSpecialCase.create!(reader: @ann, special_case: SpecialCase.create!(name: attributes.to_s, **attributes), ends_on: choices.delete(:ends_on))
        everything - charged(quote(@ann.reload, **choices))
      end
      marked = SpecialCase.base_charges.pluck(:key) & everything
      assert_equal marked.sort, free.({ free_subscription: true }).sort
      assert_equal [levy], free.({ free_levies: true })
      assert_equal [magazine], free.({ free_magazine: true })
      assert_empty free.({ note: "only a note" })
      assert_empty free.({ free_levies: true, note: "a" }, ends_on: Date.new(2026, 12, 31)), "ended before the subscription begins"
      assert_equal [levy], free.({ free_levies: true, note: "b" }, ends_on: Date.new(2027, 1, 1))
    end

    test "the members report has a column for each" do
      life = SpecialCase.create!(name: "Life member", code: "107")
      SpecialCase.create!(name: "Trustee")
      ReaderSpecialCase.create!(reader: @ann, special_case: life)
      paid_subscription(begins_on: Date.new(2026, 1, 1), expires_on: Date.new(2026, 12, 31), paid_on: Date.new(2026, 1, 5), level: "0-10", main_group: @waikato.id)
      get "/admin/reports/members"
      heads, *rows = CSV.parse(response.body)
      ann = heads.zip(rows.find { _1[0] == @ann.id.to_s }).to_h
      assert_equal %w[107 true false], ann.values_at("special_cases", "life_member", "trustee")
    end

    test "old codes on readers are listed, and adding a case for one gives it to them" do
      bo = RadiantReader::Reader.create!(forename: "Bo", surname: "Grower", email: "bo@example.nz", password: "Pinewood7", password_confirmation: "Pinewood7")
      @ann.update_columns(special_cases: "107 1107")
      bo.update_columns(special_cases: " 107  107 ")
      get PATH
      assert_equal ["107: 2 readers", "1107: one reader"], css_select("#old_codes li").map { _1.text.squish.sub(/ Add.*/, "") }
      get "/admin/readers/#{@ann.id}/edit"
      assert_select "#reader_old_codes", /107, 1107/
      get "#{PATH}/wizard?code=107"
      assert_select "#case_code[value='107']"
      answer "next", "answers[name]" => "Life member"
      4.times { answer }
      assert_select ".effect", /2 readers have the old code 107/
      answer "save"
      assert_equal [@ann.id, bo.id].sort, SpecialCase.sole.reader_special_cases.pluck(:reader_id).sort
      assert_equal "107 1107", @ann.reload.special_cases, "kept as a record"
      # Taken off one reader, it stays off when the case is changed.
      bo.reader_special_cases.destroy_all
      SpecialCase.sole.update!(note: "x")
      assert_empty bo.reader_special_cases.reload
      get PATH
      assert_equal ["1107: one reader"], css_select("#old_codes li").map { _1.text.squish.sub(/ Add.*/, "") }
    end

    test "the old settings become cases that mean the same, once" do
      @ann.update_columns(special_cases: "101 204")
      old = { "membership.special_cases" => "Life member = 107\r\nBranch life member = 101\nPaid branch life member = 111\nComplimentary = 102\nDirect debit = 204",
              "membership.print_notes" => "107 = Thank you = really\n110 = Paid by PF Olsen", "membership.pricing.life_member_codes" => "107 101",
              "membership.pricing.main_group_levy_waived_codes" => "111", "membership.pricing.complimentary_magazine_codes" => "102",
              "membership.magazine.free_for_life_members?" => "true" }
      old.each { |key, value| Settings::ConfigRow.create!(key:, value:) }
      OldSpecialCases.move_settings!
      all = SpecialCase::FREE
      assert_equal({ "107" => all, "101" => all, "111" => %w[free_levies], "102" => %w[free_magazine], "204" => [], "110" => [] },
                   SpecialCase.all.to_h { [_1.code, _1.free] })
      assert_equal ["Special case 110", "Paid by PF Olsen"], SpecialCase.find_by(code: "110").then { [_1.name, _1.note] }
      assert_equal "Thank you = really", SpecialCase.find_by(code: "107").note
      assert_equal ["Branch life member", "Direct debit"], @ann.special_cases_on.map(&:name)
      assert_equal 0, Settings::ConfigRow.where(key: OldSpecialCases::SETTINGS.values).count
      assert_empty OldSpecialCases.move_settings!, "nothing the second time"
      # Without main groups the levies had a setting of their own.
      made = OldSpecialCases.cases({ **old, "membership.pricing.group_levies_waived_codes" => "204", "membership.magazine.free_for_life_members?" => "false" }, main_group: false)
      assert_equal %w[204], made.select { _1[:free_levies] }.map { _1[:code] }
      assert_equal %w[102], made.select { _1[:free_magazine] }.map { _1[:code] }
    end
  end
end
