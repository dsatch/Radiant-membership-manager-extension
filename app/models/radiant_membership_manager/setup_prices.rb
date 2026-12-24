module RadiantMembershipManager
  # The setup wizard's prices: the levels and tiers tables, as on the
  # settings page (SetupTables), and a levy for each group members can
  # choose (GroupLevy).
  class SetupPrices
    attr_reader :tables, :levies

    def initialize(params = nil)
      @params = params
      @tables = SetupTables.new(params) if params
      @levies = joinable.map { GroupLevy.new(_1) }.select(&:offered?)
      assign if params&.dig(:levies)
    end

    def errors
      @errors ||= (tables ? tables.errors.map { |key, message| "#{key} #{message}" } : []) +
                  levies.flat_map { |levy| levy.errors.map { "#{levy.group.name} #{_1}" } }
    end

    def save
      return false if errors.any?

      tables.save!
      levies.each(&:save!)
      true
    end

    private

    def joinable
      ids = Pricing.new.tree.ids_below(RadiantMembershipManager.organisation.members_group_id)
      groups = RadiantReader::Group.where(id: ids).index_by(&:id)
      ids.filter_map { groups[_1] }
    end

    # Whether a group is offered isn't asked here, so it stays as it was.
    def assign
      levies.each do |levy|
        posted = @params.dig(:levies, levy.group.id.to_s) or next
        values = posted.permit(:annual_levy, :current_account_code, :advance_account_code).to_h
        active = levy.record.new_record? || levy.record.active
        levy.assign(levy.record.attributes.slice(*GroupLevy::FIELDS).merge(values, "active" => active ? "1" : "0").tap do |all|
          all.delete("annual_levy") if levy.record.new_record? && values["annual_levy"].blank? && values.values.all?(&:blank?)
        end)
      end
    end
  end
end
