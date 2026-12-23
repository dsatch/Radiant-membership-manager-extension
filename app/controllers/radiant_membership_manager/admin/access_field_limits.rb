module RadiantMembershipManager
  module Admin
    # Only administrators change the page fields that say who a group's
    # group admins are (AdministeredGroups::ACCESS_FIELDS), or add them, as Dean
    # decided on 24 December 2026. Radiant lets anyone who can edit a page
    # change its fields. On every page, since any page can be made a
    # group's home page later.
    #
    # The page form sends every field each time, so for anyone else these
    # are left out and the rest of the page is saved. The group admin
    # pages, where a group's secretary changes them, have their own rules.
    module AccessFieldLimits
      extend ActiveSupport::Concern

      # Whether a name is one of the fields, or one the database could take
      # for it: MySQL ignores case, accents and spaces at the end.
      def self.access_field?(name)
        plain = ActiveSupport::Inflector.transliterate(name.to_s.scrub.unicode_normalize(:nfkd), "")
        AdministeredGroups::ACCESS_FIELDS.include?(plain.downcase.gsub(/[^a-z0-9_]/, ""))
      end

      # For Radiant's page controller.
      module Pages
        extend ActiveSupport::Concern

        included { before_action :keep_access_fields }

        private

        def keep_access_fields
          page = params[:page]
          return if current_user&.admin? || !page.is_a?(ActionController::Parameters)

          page.delete(:field_ids) # would move fields here from other pages
          fields = page[:fields_attributes]
          keys = fields.is_a?(Array) ? fields.each_index.to_a : (fields.respond_to?(:keys) ? fields.keys : [])
          stored = ::PageField.where(id: keys.filter_map { fields[_1][:id].presence }).index_by { _1.id.to_s }
          kept_out = keys.select { |key| [fields[key][:name], stored[fields[key][:id].to_s]&.name].any? { AccessFieldLimits.access_field?(_1) } }
          return if kept_out.empty?

          changed = kept_out.any? { |key| access_field_changed?(fields[key], stored[fields[key][:id].to_s]) }
          fields.is_a?(Array) ? page[:fields_attributes] = fields.values_at(*(keys - kept_out)) : kept_out.each { fields.delete(_1) }
          flash[:error] = t("radiant_membership_manager.access_fields.not_changed") if changed && %w[create update].include?(action_name)
        end

        def access_field_changed?(posted, field)
          return posted[:content].present? unless field

          ActiveModel::Type::Boolean.new.cast(posted[:_destroy].presence) || (posted.key?(:content) && posted[:content].to_s != field.content.to_s) ||
            (posted.key?(:name) && posted[:name] != field.name)
        end
      end

      # For Radiant's page field controller: it draws the row for a field
      # being added to the page form, and changes a field by its own id.
      module Fields
        extend ActiveSupport::Concern

        included { before_action :refuse_access_fields }

        private

        def refuse_access_fields
          return if current_user&.admin?

          posted = params[:page_field]
          names = [(posted[:name] if posted.is_a?(ActionController::Parameters)), ::PageField.find_by(id: params[:id])&.name]
          return if names.none? { AccessFieldLimits.access_field?(_1) }

          # A row, since the form adds whatever it's sent to its table.
          render partial: "radiant_membership_manager/admin/pages/access_fields_row", formats: [:html], status: :forbidden
        end
      end
    end
  end
end
