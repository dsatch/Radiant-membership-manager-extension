require "test_helper"
require "json"
require "open3"
require "rbconfig"

class NewsletterChoicesTest < Minitest::Test
  OLD = File.expand_path("../legacy/stnz/update_reader_newsletter_preferences.rb", __dir__)
  ORG = { "membership.name" => "NZFFA", "membership.website" => "https://www.nzffa.org.nz",
          "membership.sender_email" => "noreply@nzffa.org.nz", "membership.secretary_group_id" => "219",
          "membership.members_group_id" => "232", "membership.newsletter_group_id" => "211",
          "membership.non_members_group_id" => "255" }.freeze

  def setup
    I18n.backend = I18n::Backend::Simple.new
    I18n.load_path = RadiantMembershipManager::LOCALE_FILES
    I18n.available_locales = [:en]
  end

  def choices(settings = ORG) = RadiantMembershipManager::NewsletterChoices.new(organisation: RadiantMembershipManager::Organisation.from_settings(settings))

  # Runs Specialty Timbers' UpdateReaderNewsletterPreferences in a
  # separate Ruby, its one newsletter group being 211: each case is the
  # reader's groups and whether the box was ticked.
  def old_results(cases)
    script = <<~'RUBY'
      require "json"
      old, cases = ARGV[0], JSON.parse(ARGV[1])
      class StnzSettings; def self.fft_newsletter_group_id = 211; end
      class Group; def self.find(id) = id; end
      load old
      class Form
        include UpdateReaderNewsletterPreferences
        attr_reader :reader, :newsletter_alert
        def initialize(ids, ticked) = (@reader, @params = Struct.new(:groups).new(ids.dup), ticked ? { "receive_fft_newsletter" => "1" } : {})
        def params = @params
        def run = update_newsletter_preference
      end
      puts JSON.generate(cases.map { |ids, ticked| f = Form.new(ids, ticked); f.run; [f.reader.groups, f.newsletter_alert] })
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, OLD, JSON.generate(cases))
    assert status.success?, err
    JSON.parse(out)
  end

  NOTICES = { "Subscribed to newsletter." => :subscribed, "Unsubscribed from newsletter." => :unsubscribed, nil => nil }.freeze

  def test_the_newsletter_box_matches_specialty_timbers
    cases = [[[5], true], [[5, 211], true], [[211, 5], false], [[5], false], [[], true], [[211, 255], false]]
    old_results(cases).zip(cases).each do |(old_ids, old_notice), (ids, ticked)|
      new_ids, notice = choices.update(:account, ids, ticked ? [:newsletter] : [])
      assert_equal old_ids.sort, new_ids.sort, ids.inspect
      expected = NOTICES.fetch(old_notice)
      expected.nil? ? assert_nil(notice) : assert_equal(expected, notice)
    end
    assert_equal ["Subscribed to newsletter.", "Unsubscribed from newsletter."],
                 %i[subscribed unsubscribed].map { I18n.t("radiant_membership_manager.newsletter.#{_1}", locale: :en) }
  end

  def test_the_boxes_on_each_form
    c = choices
    box = RadiantMembershipManager::NewsletterChoices::Box
    assert_equal [box.new(:newsletter, 211, true), box.new(:non_members, 255, true)], c.boxes(:registration), "both shown and ticked"
    assert_equal [box.new(:newsletter, 211, false)], c.boxes(:account, [255]), "no non-members box in account settings"
    assert_equal [box.new(:newsletter, 211, true), box.new(:non_members, 255, false)], c.boxes(:admin, [211])
    assert_equal [], choices(ORG.merge("membership.newsletter_group_id" => nil, "membership.non_members_group_id" => nil)).boxes(:registration)
    assert_raises(KeyError) { c.boxes(:other) }
  end

  def test_saving_each_form
    c = choices
    assert_equal [[5, 255], nil], c.update(:account, [5, 211, 255], [:newsletter]).then { |ids, n| [ids - [211], n] }
    assert_equal [[5, 255], :unsubscribed], c.update(:account, [5, 211, 255], []), "account settings leave the non-members group alone"
    assert_equal [[211, 255], :subscribed], c.update(:registration, [], %i[newsletter non_members])
    assert_equal [[255], nil], c.update(:registration, [], %i[non_members])
    assert_equal [[211], nil], c.update(:admin, [211, 255], %i[newsletter]), "an admin can take a reader out of the non-members group"
  end
end
