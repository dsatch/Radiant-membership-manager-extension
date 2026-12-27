module RadiantMembershipManager
  # A reader group's levy and Xero accounts, as its edit page shows and
  # saves them: from the old group form's levy and "Xero account codes"
  # fields, now a SubscriptionGroupRecord (Dean, 21 December 2026). Any
  # group a subscription can include has them (the old form showed them
  # for NZFFA's marketplace group only): a group below the members group
  # with no groups below it, apart from the magazine's groups.
  class GroupLevy
    FIELDS = %w[annual_levy current_account_code advance_account_code admin_current_account_code
                admin_advance_account_code active].freeze

    # For RadiantReader::Group: a deleted group's levy goes with it, as one
    # left behind stops the levies adding up, and so stops anyone joining.
    module Deleted
      extend ActiveSupport::Concern

      included { after_destroy { SubscriptionGroupRecord.where(group_id: id).delete_all } }
    end

    attr_reader :group, :record, :errors

    def initialize(group, organisation: RadiantMembershipManager.organisation)
      @group = group
      @organisation = organisation
      @record = SubscriptionGroupRecord.find_or_initialize_by(group_id: group.id) if group.persisted?
      @errors = []
    end

    def offered? = !record.nil? && joinable?
    def main_group? = @organisation.main_group?

    # posted: the form's subscription_group fields. A group with no levy
    # row and nothing entered gets none.
    def assign(posted)
      values = posted.to_h.slice(*FIELDS).transform_values { _1.to_s.strip.presence }
      values["active"] = values["active"] == "1"
      return if record.new_record? && values.except("active").values.all?(&:nil?)

      record.assign_attributes(values)
      @assigned = true
      @errors = SubscriptionGroups.errors([record.to_rule], **rules_context).map(&:last)
    rescue ArgumentError, TypeError
      @errors = ["needs a levy of 0 or more"]
    end

    def save! = (record.save! if @assigned)

    private

    def joinable?
      SubscriptionGroups.joinable_groups(*rules_context.values_at(:tree, :members_group_id, :excluded_group_ids))
                        .any? { _1.id == group.id }
    end

    def rules_context
      @rules_context ||= { tree: Pricing.new(@organisation).tree, members_group_id: @organisation.members_group_id.to_i,
                           excluded_group_ids: MagazineTierRecord.where.not(group_id: nil).pluck(:group_id) }
    end
  end
end
