require "radiant_membership_manager/reports"

module RadiantMembershipManager
  # The newsletter selection report: a CSV of the readers in one group
  # (such as a newsletter's mailing list) who are also in any of some
  # other groups, with their names and email addresses. Ported from
  # NZFFA's Admin::ReportsController#national_newsletter_members_selection
  # (bf0b6f3), which listed national newsletter readers (group 211) who
  # were past members, NZFFA members or small-scale owners (groups 232,
  # 237 and 255). The groups now come from settings; the engine offers the
  # report only when both are set. (The old one wasn't linked from the
  # reports page.)
  class NewsletterSelection
    COLUMNS = %w[forename surname email].freeze

    attr_reader :organisation, :group_id, :target_group_ids

    def initialize(organisation:, **groups)
      groups = organisation.newsletter_selection_settings if groups.empty?
      raise ArgumentError, "the newsletter selection report needs its groups" unless groups
      @organisation = organisation
      @group_id, @target_group_ids = groups.fetch(:group_id), groups.fetch(:target_group_ids).freeze
    end

    # The readers in the group who are in any of the target groups, in
    # the order given (the old report's was by name, as the reader
    # extension orders readers). As before, every such reader is listed,
    # whatever their subscription, activation or email address.
    def selected?(reader) = reader.group_ids.include?(group_id) && reader.group_ids.intersect?(target_group_ids)

    def rows(readers)
      [[*Reports.id_columns(organisation), *COLUMNS],
       *readers.select { |r| selected?(r) }.map { |r| [*Reports.ids(r, organisation), r.forename, r.surname, r.email] }]
    end

    def csv(readers) = Reports.csv(rows(readers))

    # The download's file name, such as
    # nzffa_newsletter_selection_2026-12-14.csv. (The old one,
    # newsletter_readers_intersect_past_member_or_nzffa_member_or_small_scale_owner,
    # named NZFFA's groups, had no date, and closed its quotes before ".csv".)
    def filename(on:) = Reports.filename(organisation.short_name, "newsletter_selection", on:)
  end
end
