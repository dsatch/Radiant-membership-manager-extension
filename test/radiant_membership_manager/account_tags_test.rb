require "test_helper"
require "json"
require "open3"
require "rbconfig"

class AccountTagsTest < Minitest::Test
  AccountTags = RadiantMembershipManager::AccountTags
  OLD = File.expand_path("../legacy/marketplace/marketplace.rb", __dir__)
  NAMES = [nil, "Jo Bloggs", "Smith & Sons", "O'Brien"].freeze

  def setup
    I18n.backend = I18n::Backend::Simple.new
    I18n.load_path = RadiantMembershipManager::LOCALE_FILES
    I18n.available_locales = [:en]
  end

  # Renders the marketplace's three tags for each reader name, in a
  # separate Ruby with Radiant::Taggable and Reader.current stubbed.
  def old_results(names = NAMES)
    script = <<~'RUBY'
      require "json"
      module Radiant; module Taggable
        def self.included(base) = base.extend(ClassMethods)
        module ClassMethods
          def desc(*) = nil
          def tags = (@tags ||= {})
          def tag(name, &block) = tags[name] = block
        end
      end; end
      Reader = Struct.new(:name) do
        class << self; attr_accessor :current; end
      end
      load ARGV[0]
      out = JSON.parse(ARGV[1]).map do |name|
        Reader.current = name && Reader.new(name)
        %w[hello_or_login hello_or_blank register].to_h { |t| [t, Marketplace.tags.fetch(t).call(nil)] }
      end
      puts JSON.generate(out)
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, JSON.generate(names))
    assert status.success?, err
    JSON.parse(out)
  end

  # The old links, but for the account details, which are two forms now, and
  # the registration form's address (Dean, 26 December 2026).
  def as_now(html)
    html.sub("<a href='/membership/details/'>Your Account</a>",
             "<a href='/account/edit_profile'>Contact details</a> | <a href='/account/preferences'>Email and password</a>").sub(%r{/membership/register(/?)}, '/account/register\1')
  end

  # HTML treats runs of spaces and line breaks alike; the old tags had
  # their source code's indentation in them.
  def squish(html) = html.gsub(/\s+/, " ").strip

  def test_the_same_as_the_marketplace_for_ordinary_names
    old_results(NAMES.first(2)).zip(NAMES).each do |old, name|
      assert_equal as_now(squish(old["hello_or_login"])), squish(AccountTags.hello_or_login(reader_name: name)), name.inspect
      assert_equal as_now(squish(old["hello_or_blank"])), squish(AccountTags.hello_or_blank(reader_name: name)), name.inspect
      assert_equal as_now(squish(old["register"])), squish(AccountTags.register), name.inspect
    end
  end

  # Fixed: the name is escaped, so it shows as typed.
  def test_names_are_escaped
    old = old_results(["<b>Jo</b> & Co"]).first
    assert_includes old["hello_or_login"], "Hello <b>Jo</b> & Co."
    assert_includes AccountTags.hello_or_login(reader_name: "<b>Jo</b> & Co"), "Hello &lt;b&gt;Jo&lt;/b&gt; &amp; Co."
    assert_includes AccountTags.hello_or_blank(reader_name: "O'Brien"), "Hello O&#39;Brien."
    old_results(NAMES.last(2)).zip(NAMES.last(2)).each do |o, name|
      assert_equal as_now(squish(o["hello_or_login"])).sub(name, ERB::Util.html_escape(name)),
                   squish(AccountTags.hello_or_login(reader_name: name)), "only the name differs"
    end
  end

  # Fixed: the account links follow reader's reader.preferences_path.
  def test_account_links_follow_readers_setting
    paths = AccountTags::Paths.for(account_prefix: "/members/")
    html = AccountTags.hello_or_login(reader_name: "Jo", paths:)
    assert_includes html, "<a href='/members/'>Dashboard</a> | <a href='/members/edit_profile'>Contact details</a> | <a href='/members/preferences'>Email and password</a>"
    refute_includes html, "Directory"
    assert_includes html, "<a href='/members/logout'>Logout</a>"
    assert_includes AccountTags.hello_or_login(reader_name: nil, paths:), "<a href='/members/login'>Login</a>"
  end

  def test_the_directory_when_there_is_one
    html = AccountTags.hello_or_blank(reader_name: "Jo", paths: AccountTags::Paths.for(directory: "people"))
    assert_includes html, "<a href='/people'>Directory</a> | <a href='/account/logout'>"
  end

  def test_blank_when_signed_out
    assert_equal "", AccountTags.hello_or_blank(reader_name: nil)
  end

  def test_wording_comes_from_the_locale_file
    I18n.t("radiant_membership_manager.account_tags.hello", name: "x") # load the files first
    I18n.backend.store_translations(:en, radiant_membership_manager: { account_tags: { hello: "Kia ora %{name}.", signup: "Join" } })
    assert_match(/\AKia ora Jo\. /, AccountTags.hello_or_login(reader_name: "Jo"))
    assert_includes AccountTags.hello_or_login(reader_name: nil), ">Join</a>"
  end

  def test_the_side_by_side_test_notices_a_changed_link
    old = as_now(squish(old_results(["Jo"]).first["hello_or_login"]))
    refute_equal old, squish(AccountTags.hello_or_login(reader_name: "Jo", paths: AccountTags::Paths.for(account_prefix: "members")))
  end
end
