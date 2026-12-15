require "test_helper"
require "json"
require "open3"
require "rbconfig"

class PaymentNoticeTest < Minitest::Test
  include RadiantMembershipManager

  OLD = File.expand_path("../legacy/nzffa", __dir__)
  N = PaymentNotice

  ORG = { "membership.name" => "New Zealand Farm Forestry Association Inc.", "membership.short_name" => "NZFFA",
          "membership.website" => "https://www.nzffa.org.nz", "membership.sender_email" => "noreply@nzffa.org.nz",
          "membership.secretary_group_id" => "219", "membership.back_office_emails" => "admin@nzffa.org.nz",
          "membership.member_id_label" => "Membership ID" }.freeze

  def setup
    I18n.backend = I18n::Backend::Simple.new
    I18n.load_path = RadiantMembershipManager::LOCALE_FILES
    I18n.available_locales = [:en]
  end

  def organisation(**changes) = Organisation.from_settings(ORG.merge(changes))

  # Renders NZFFA's old views (copies in test/legacy/nzffa) in a separate
  # Ruby, with ERB as ActionMailer ran it.
  def old_body(kind, name:, membership_id:, address:)
    script = <<~'RUBY'
      require "erb"
      require "json"
      data = JSON.parse(ARGV[1])
      @member = Struct.new(:name, :nzffa_membership_id, :postal_address).new(*data.values_at("name", "membership_id", "address"))
      print ERB.new(File.read(ARGV[0]), trim_mode: "-").result(binding)
    RUBY
    view = File.join(OLD, "back_office_mailer/#{kind}.erb")
    out, err, status = Open3.capture3(RbConfig.ruby, "-e", script, view, JSON.generate({ name:, membership_id:, address: }))
    assert status.success?, err
    out
  end

  # The old views said "his"; the notices now say "their", as decided for
  # the back-office notices.
  def test_the_bodies_match_the_old_views
    [{ name: "Ann Smith", membership_id: "1234", address: "12 Main Road\nRotorua 3010" },
     { name: "Bo", membership_id: "", address: "" }].each do |details|
      N::KINDS.each do |kind|
        old = old_body(kind, **details).sub(" his ", " their ")
        assert_equal old, N.new(organisation:, kind:, **details).body, [kind, details].inspect
      end
    end
  end

  def test_the_subjects_and_addresses
    old = File.read(File.join(OLD, "back_office_mailer.rb"))
    assert_includes old, 'subject    "A member has just paid his subscription renewal online - NZFFA ID #{member.nzffa_membership_id}"'
    assert_includes old, 'subject    "A new member has just paid his registration online - NZFFA ID #{member.nzffa_membership_id}"'
    renewal = N.new(organisation: organisation("membership.member_id_label" => "NZFFA ID"), kind: :member_renewed_online,
                    name: "Ann", membership_id: "1234", address: "")
    assert_equal "A member has just paid their subscription renewal online - NZFFA ID 1234", renewal.subject
    joined = N.new(organisation: organisation("membership.member_id_label" => "NZFFA ID"), kind: :new_member_paid_registration,
                   name: "Ann", membership_id: "1234", address: "")
    assert_equal "A new member has just paid their registration online - NZFFA ID 1234", joined.subject
    assert_equal [["admin@nzffa.org.nz"], "NZFFA <noreply@nzffa.org.nz>"], [renewal.to, renewal.from]
    assert_raises(ArgumentError) { N.new(organisation:, kind: :other, name: "A", membership_id: "1", address: "") }
  end

  def test_the_kind_comes_from_the_reader_s_paid_orders
    assert_equal :new_member_paid_registration, OrderPayment.online_notice(paid_orders: 1)
    assert_equal :member_renewed_online, OrderPayment.online_notice(paid_orders: 2)
    assert_equal N::KINDS.sort, [OrderPayment.online_notice(paid_orders: 1), OrderPayment.online_notice(paid_orders: 2)].sort
  end
end
