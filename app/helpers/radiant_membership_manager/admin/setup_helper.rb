module RadiantMembershipManager
  module Admin
    # The Setup page's words, and where each thing it finds is put right.
    module SetupHelper
      def st(key, **) = t("radiant_membership_manager.admin.setup.#{key}", **)

      def setup_list(found, id)
        lines = found.map { |place, message| tag.li(safe_join([message, " ", setup_link(place)])) }
        tag.ul(safe_join(lines), id:)
      end

      def setup_link(place)
        case place
        when "content" then link_to st("links.content"), admin_pages_path
        when "design" then link_to st("links.design"), admin_layouts_path
        when "settings" then link_to st("links.settings"), edit_admin_reader_settings_path(section: "membership")
        else link_to st("links.guide"), admin_setup_guide_question_path(place)
        end
      end
    end
  end
end
