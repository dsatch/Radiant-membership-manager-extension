require "test_helper"
require "json"
require "open3"
require "rbconfig"

# Runs Specialty Timbers' MembershipController and its newsletter code
# (test/legacy/stnz) on the same forms as the port, and compares what each
# page does.
class MembershipPagesTest < Minitest::Test
  OLD = File.expand_path("../legacy/stnz", __dir__)
  P = RadiantMembershipManager::MembershipPages
  SECRETARIES = 219
  NEWSLETTER = 211
  ORG = { "membership.name" => "Specialty Timbers NZ", "membership.short_name" => "STNZ",
          "membership.website" => "https://www.stnz.example", "membership.sender_email" => "noreply@stnz.example",
          "membership.secretary_group_id" => SECRETARIES.to_s, "membership.newsletter_group_id" => NEWSLETTER.to_s,
          "membership.after_signup_path" => "/join/registered", "membership.member_id_label" => "Membership ID" }.freeze

  GOOD = { "forename" => "Aroha", "surname" => "Ngata", "pdnlb" => "aroha@example.nz", "email" => "",
           "password" => "secret1", "password_confirmation" => "secret1", "phone" => "07 555 0101",
           "post_line1" => "1 Pine Road", "post_city" => "Taupo", "postcode" => "3330" }.freeze
  # Fields the form doesn't have, which the old pages saved when posted.
  SNEAKY = { "is_secretary" => "1", "special_cases" => "107", "nzffa_membership_id" => "999",
             "disallow_renewal_mails" => "1" }.freeze

  EXISTING = { "forename" => "Sam", "surname" => "Brown", "email" => "sam@example.nz", "phone" => "07 555 0202",
               "post_line1" => "2 Rimu Street", "post_city" => "Rotorua", "postcode" => "3010" }.freeze

  # Each case: the page, the form posted (nil: just opened), who is
  # signed in (nil, :member or :secretary), their groups, and the
  # newsletter box.
  CASES = {
    "register opened" => [:register, nil, nil, [], true],
    "register spam" => [:register, GOOD.merge("email" => "bot@example.com"), nil, [], true],
    "register spam, whitespace only" => [:register, GOOD.merge("email" => "  "), nil, [], true],
    "register" => [:register, GOOD, nil, [], true],
    "register, no surname" => [:register, GOOD.merge("surname" => ""), nil, [], true],
    "register, passwords differ" => [:register, GOOD.merge("password_confirmation" => "secret2"), nil, [], true],
    "register, short password" => [:register, GOOD.merge("password" => "abc", "password_confirmation" => "abc"), nil, [], true],
    "register, no email" => [:register, GOOD.except("pdnlb"), nil, [], true],
    "register signed in" => [:register, GOOD, :member, [NEWSLETTER], true],
    "register by secretary" => [:register, GOOD, :secretary, [SECRETARIES], true],
    "register by secretary, no newsletter" => [:register, GOOD, :secretary, [SECRETARIES], false],
    "register by secretary, spaced name" => [:register, GOOD.merge("forename" => "Aroha  Mere "), :secretary, [SECRETARIES], true],
    "register, no password" => [:register, GOOD.merge("password" => "", "password_confirmation" => ""), nil, [], true],
    "register by secretary, no surname" => [:register, GOOD.merge("surname" => " "), :secretary, [SECRETARIES], true],
    "update opened" => [:update, nil, :member, [NEWSLETTER], true],
    "update spam" => [:update, { "email" => "x@example.com", "pdnlb" => "sam@example.nz" }, :member, [NEWSLETTER], true],
    "update phone" => [:update, EXISTING.merge("pdnlb" => "sam@example.nz", "email" => "", "phone" => "021 555",
                                               "password" => "", "password_confirmation" => ""), :member, [NEWSLETTER], true],
    "update, leave newsletter" => [:update, EXISTING.merge("pdnlb" => "sam@example.nz", "email" => "", "password" => "",
                                                           "password_confirmation" => ""), :member, [NEWSLETTER], false],
    "update, join newsletter" => [:update, EXISTING.merge("pdnlb" => "sam@new.example", "email" => ""), :member, [], true],
    "update password" => [:update, EXISTING.merge("pdnlb" => "sam@example.nz", "email" => "", "password" => "longer1",
                                                  "password_confirmation" => "longer1"), :member, [], false],
    "update, passwords differ" => [:update, EXISTING.merge("pdnlb" => "sam@example.nz", "email" => "", "password" => "longer1",
                                                           "password_confirmation" => "longer2"), :member, [], false],
    "update, only a confirmation" => [:update, EXISTING.merge("pdnlb" => "sam@example.nz", "email" => "", "password" => "",
                                                              "password_confirmation" => "other1"), :member, [], false],
    "update, no surname" => [:update, EXISTING.merge("pdnlb" => "sam@example.nz", "email" => "", "surname" => ""),
                             :member, [NEWSLETTER], true]
  }.freeze

  def setup
    I18n.backend = I18n::Backend::Simple.new
    I18n.load_path = RadiantMembershipManager::LOCALE_FILES
    I18n.available_locales = [:en]
  end

  def organisation(settings = {}) = RadiantMembershipManager::Organisation.from_settings(ORG.merge(settings))
  def choices(org = organisation) = RadiantMembershipManager::NewsletterChoices.new(organisation: org)

  # The old reader model's rules that these forms meet: names and email
  # present, the email an address, and a new or changed password of at
  # least five characters, confirmed. A blank password on an existing
  # reader leaves it unchanged (authlogic ignored blank passwords).
  VALIDATE = <<~'RUBY'
    def self.reader_errors(attrs, new_record:)
      errors = []
      %w[forename surname email].each { |f| errors << "#{f} blank" if attrs[f].to_s.strip.empty? }
      errors << "email invalid" unless attrs["email"].to_s.include?("@")
      if new_record || !attrs["password"].to_s.empty?
        errors << "password short" if attrs["password"].to_s.length < 5
        errors << "password unconfirmed" unless attrs["password"] == attrs["password_confirmation"]
      end
      errors
    end
  RUBY
  module Rules; end
  Rules.module_eval(VALIDATE)

  def old_script
    <<~RUBY
      require "json"; require "date"
      require "active_support"
      require "active_support/core_ext/object/blank"
      require "active_support/core_ext/hash/indifferent_access"
      legacy, input = ARGV[0], JSON.parse(ARGV[1])
      module Rules; #{VALIDATE}; end
      module StnzSettings; def self.fft_newsletter_group_id = #{NEWSLETTER}; def self.fft_marketplace_group_id = 60; end
      class Page; def self.find(id) = Struct.new(:path).new(id == 1284 ? "/join/registered" : "/page-\#{id}"); end
      Group = Struct.new(:id) do
        def self.find(id) = new(id)
      end
      # A reader: any field can be set, as with Rails 2.3's mass assignment.
      class Reader
        attr_accessor :attrs, :groups, :log, :new_record
        def initialize(attrs = {})
          @attrs, @groups, @log, @new_record = {}, [], [], true
          (attrs || {}).each { |k, v| send("\#{k}=", v) }
        end
        def is_secretary=(v)
          v.to_s == "1" ? @groups |= [Group.new(#{SECRETARIES})] : @groups -= [Group.new(#{SECRETARIES})]
        end
        def is_secretary = @groups.include?(Group.new(#{SECRETARIES}))
        def password=(v)
          @attrs["password"] = v unless v.blank?
        end
        def method_missing(name, *args)
          name.to_s.end_with?("=") ? @attrs[name.to_s.chomp("=")] = args.first : @attrs[name.to_s]
        end
        def respond_to_missing?(*) = true
        def name = "\#{@attrs['forename']} \#{@attrs['surname']}".squeeze(" ")
        def valid? = Rules.reader_errors(@attrs, new_record: @new_record).empty?
        def save = valid? && (@log << "saved"; @new_record = false; true)
        def save! = save || raise("invalid")
        def update_attributes(h) = (h.each { |k, v| send("\#{k}=", v) }; save)
        def send_activation_message = @log << "activation sent"
      end
      class MarketplaceController
        REGISTER_PATH = '/membership/register'
        FFT_MEMBERS_AREA_PATH = '/members/membership'
        def self.radiant_layout(*) = nil
        def self.before_filter(*) = nil
        attr_accessor :params, :current_reader, :flash, :out, :session
        def redirect_to(path) = (@out["redirect"] ||= path; true)
        def render(options) = (@out["layout"] = options)
        def request = Struct.new(:xhr?).new(false)
        def update_membership_path = "/membership/update"
      end
      load File.join(legacy, "update_reader_newsletter_preferences.rb")
      load File.join(legacy, "membership_controller.rb")
      out = input.to_h do |name, (action, posted, who, group_ids, ticked, existing)|
        c = MembershipController.new
        c.out, c.flash, c.session = {}, {}, {}
        c.params = ActiveSupport::HashWithIndifferentAccess.new(posted ? { "reader" => posted } : {})
        c.params["receive_fft_newsletter"] = "1" if ticked
        if who
          r = Reader.new(existing)
          r.new_record = false
          r.groups = group_ids.map { Group.new(_1) }
          c.current_reader = r
        end
        c.send(action)
        reader = c.instance_variable_get(:@reader)
        [name, { "redirect" => c.out["redirect"], "notice" => c.flash[:notice]&.strip,
                 "saved" => reader&.log&.include?("saved") || false, "attrs" => reader&.attrs,
                 "group_ids" => reader&.groups&.map(&:id)&.sort, "activated" => !reader&.attrs&.dig("activated_at").nil?,
                 "activation_sent" => reader&.log&.include?("activation sent") || false,
                 "clear_password" => reader&.attrs&.dig("clear_password") }]
      end
      puts JSON.generate(out)
    RUBY
  end

  def old_results
    @old_results ||= begin
      input = CASES.transform_values { |(action, posted, who, groups, ticked)| [action, posted, who, groups, ticked, EXISTING] }
      stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", old_script, OLD, JSON.generate(input))
      assert status.success?, stderr
      JSON.parse(stdout)
    end
  end

  # What the port does with a case, in the old results' terms: the reader
  # as the engine would save it.
  def port(action, posted, who, group_ids, ticked, org: organisation, next_for_secretary: "/conference_subscriptions/invite/")
    boxes = ticked ? %i[newsletter non_members] : []
    if action == :register
      attrs = posted && P.attributes(posted)
      errors = attrs ? Rules.reader_errors(attrs, new_record: true) : []
      outcome = P.register(posted, signed_in: !who.nil?, secretary: P.secretary?(group_ids, org), organisation: org,
                                   choices: choices(org), errors:, ticked: boxes, next_for_secretary:)
      before, start_groups = {}, []
    else
      attrs = posted && P.attributes(posted)
      errors = attrs ? Rules.reader_errors(EXISTING.merge(attrs), new_record: false) : []
      outcome = P.update(posted, group_ids:, choices: choices(org), errors:, ticked: boxes)
      before, start_groups = EXISTING, group_ids
    end
    saved = !outcome.redirect.nil? && !outcome.attributes.nil?
    { "redirect" => outcome.redirect, "render" => outcome.render, "notice" => outcome.notice, "saved" => saved,
      "attrs" => (before.merge(outcome.attributes) if outcome.attributes), "group_ids" => (saved ? outcome.group_ids : start_groups).sort,
      "activated" => outcome.activate, "activation_sent" => outcome.send_activation,
      "clear_password" => outcome.attributes&.dig("clear_password"), "errors" => outcome.errors }
  end

  # The old result as the port gives it, with the decided changes.
  def expected(name, old)
    action, posted, who, group_ids, ticked = CASES.fetch(name)
    old = old.dup
    # The old page subscribed every new reader; the port goes by the box.
    if action == :register && who.nil? && old["saved"] && !ticked
      old["group_ids"] -= [NEWSLETTER]
    end
    old["notice"] = old["notice"]&.sub("succesful", "successful")
    # A blank password: the old reader ignored it, and its confirmation,
    # which is never stored; the port leaves both out.
    old["attrs"] = old["attrs"].except("password", "password_confirmation") if old["attrs"] && posted && posted["password"].to_s.empty?
    # No reader made (the page was just opened, or sent elsewhere): the
    # register page has no groups, the update page the reader's own.
    old["group_ids"] ||= action == :register ? [] : group_ids.sort
    old
  end

  # The clear password only counts on a saved reader: the old page set it
  # on an unsaved one too, which it only drew the form again for.
  def compared(result)
    keys = %w[redirect notice saved activated activation_sent group_ids] + (result["saved"] ? %w[clear_password] : [])
    result.slice(*keys)
  end

  def test_each_case_matches_the_old_page
    CASES.each do |name, (action, posted, who, group_ids, ticked)|
      old = expected(name, old_results.fetch(name))
      ported = port(action, posted, who, group_ids, ticked)
      assert_equal compared(old), compared(ported), name
      next unless ported["saved"]
      # The fields saved are the form's, as posted.
      old_attrs = old["attrs"].except("activated_at", "clear_password")
      assert_equal old_attrs.except("password"), ported["attrs"].except("clear_password", "password"), name
      assert_equal [old_attrs["password"]], [ported["attrs"]["password"]], name
    end
  end

  def test_what_each_page_shows
    assert_equal :register, port(:register, nil, nil, [], true)["render"]
    assert_equal :update, port(:update, nil, :member, [], true)["render"]
    {
      "register, no surname" => [:register, ["surname blank"]], "register, passwords differ" => [:register, ["password unconfirmed"]],
      "register by secretary, no surname" => [:register, ["surname blank"]], "update, no surname" => [:update, ["surname blank"]],
      "update, passwords differ" => [:update, ["password unconfirmed"]],
      "register, no password" => [:register, ["password short"]]
    }.each do |name, (page, errors)|
      ported = port(*CASES.fetch(name))
      assert_equal [page, errors, false], ported.values_at("render", "errors", "saved"), name
      refute old_results.fetch(name)["saved"], name
      assert_nil old_results.fetch(name)["redirect"], "the old page drew the form again: #{name}"
    end
    # Only a confirmation: the old reader ignored it with no password, and
    # so does the port.
    assert port(*CASES.fetch("update, only a confirmation"))["saved"]
  end

  def test_the_form_s_fields_only
    posted = GOOD.merge(SNEAKY)
    old = old_once("sneaky", [:register, posted, nil, [], true, {}])
    assert_equal [NEWSLETTER, SECRETARIES], old["group_ids"], "the old page let a new reader join the secretaries"
    assert_equal %w[107 999 1], old["attrs"].values_at("special_cases", "nzffa_membership_id", "disallow_renewal_mails")
    ported = port(:register, posted, nil, [], true)
    assert_equal [NEWSLETTER], ported["group_ids"]
    assert_equal (GOOD.keys - %w[pdnlb]).sort, ported["attrs"].keys.sort

    signed_in = old_once("sneaky update", [:update, EXISTING.merge("pdnlb" => "sam@example.nz", "email" => "").merge(SNEAKY),
                                           :member, [], false, EXISTING])
    assert_equal [SECRETARIES], signed_in["group_ids"], "the old page let a member make themself a secretary"
    ported = port(:update, EXISTING.merge("pdnlb" => "sam@example.nz", "email" => "").merge(SNEAKY), :member, [], false)
    assert_equal [], ported["group_ids"]
    assert_empty ported["attrs"].keys - P::FIELDS
  end

  def old_once(name, args)
    stdout, stderr, status = Open3.capture3(RbConfig.ruby, "-e", old_script, OLD, JSON.generate(name => args))
    assert status.success?, stderr
    JSON.parse(stdout).fetch(name)
  end

  def test_where_new_readers_and_secretaries_go
    assert_equal "/join/registered", old_results.fetch("register")["redirect"]
    assert_equal "/membership/details/", port(:register, GOOD, nil, [], true, org: organisation("membership.after_signup_path" => ""))["redirect"],
                 "NZFFA's: the details page"
    # Without a current conference a secretary comes back to register
    # someone else; the old page went to the conference's search anyway.
    assert_equal "/conference_subscriptions/invite/", old_results.fetch("register by secretary")["redirect"]
    assert_equal "/membership/register", port(:register, GOOD, :secretary, [SECRETARIES], true, next_for_secretary: nil)["redirect"]
  end

  def test_the_non_members_box
    org = organisation("membership.non_members_group_id" => "255")
    assert_equal [NEWSLETTER, 255], port(:register, GOOD, nil, [], true, org:)["group_ids"].sort
    # The update page has no non-members box, so leaves that group alone.
    assert_equal [255], port(:update, EXISTING.merge("pdnlb" => "sam@example.nz", "email" => ""), :member, [255, NEWSLETTER], false, org:)["group_ids"]
  end

  def test_the_settings_check_the_after_signup_page
    errors = RadiantMembershipManager::Organisation.errors(ORG.merge("membership.after_signup_path" => "https://elsewhere.example/x"))
    assert_equal [["membership.after_signup_path", "must be a page on this site, starting with /, such as /join/registered"]], errors
    assert_empty RadiantMembershipManager::Organisation.errors(ORG.merge("membership.after_signup_path" => ""))
  end

  def test_the_details_page
    reader = { "nzffa_membership_id" => 4321, "email" => "sam@example.nz", "post_line1" => "2 Rimu Street", "region" => "Bay of Plenty" }
    details = P.details(reader, organisation: organisation("membership.member_id_label" => "Member number"))
    assert_equal ["Member number", 4321, true], [details.member_id_label, details.member_id, details.subscription]
    # The old page's labels: each field titleized.
    assert_equal ["Email", "Phone", "Mobile", "Fax", "Organisation", "Notes", "Description", "Post Line1", "Post Line2", "Region",
                  "Postcode", "Post Organisation", "Post City", "Post Province", "Post Country"], details.rows.map(&:first)
    assert_equal ["sam@example.nz", nil, "2 Rimu Street", "Bay of Plenty"], details.rows.to_h.values_at("Email", "Phone", "Post Line1", "Region")
    refute P.details(reader, organisation: organisation("membership.features.subscription_on_details?" => "false")).subscription,
           "Specialty Timbers' page, without the subscription"
  end

  def test_who_is_a_secretary
    assert P.secretary?([5, SECRETARIES], organisation)
    refute P.secretary?([5], organisation)
  end
end
