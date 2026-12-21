require "test_helper"

module RadiantMembershipManager
  class AdminReportsTest < Minitest::Test
    def organisation(**settings) = Organisation.new({ "membership.name" => "Trees" }.merge(settings))

    def test_every_report_needs_only_its_settings
      bare = organisation("membership.features.magazine?" => "false")
      assert_equal %i[payments allocations members members_w_subscription_renewal_optout expiries], AdminReports.offered(bare)

      full = organisation("membership.features.magazine?" => "true", "membership.members_group_id" => "5",
                          "membership.reports.newsletter_group_id" => "6", "membership.reports.newsletter_target_group_ids" => "5, 7")
      assert_equal AdminReports::KEYS, AdminReports.offered(full)
      assert AdminReports.offered?(full, "deliveries")
      refute AdminReports.offered?(bare, "deliveries")
    end

    def test_main_group_counts
      groups = Groups.new([Groups::Group.new(id: 1, name: "Waikato", ancestry: nil, position: 1),
                           Groups::Group.new(id: 2, name: "Otago", ancestry: nil, position: 2)])
      assert_equal [["Otago", 2], ["Waikato", 1]], AdminReports.main_group_counts([2, nil, 1, 2, 99], groups)
      assert_equal [], AdminReports.main_group_counts([], groups)
    end
  end
end
