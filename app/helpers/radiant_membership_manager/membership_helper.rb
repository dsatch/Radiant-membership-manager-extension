module RadiantMembershipManager
  # What the member pages' views share.
  module MembershipHelper
    # A record's errors in a box, as Rails 2.3's error_messages_for drew
    # them on the old forms (f.error_messages), with its wording from the
    # locale: nothing when there are none. Tested against actionpack
    # 2.3.18's own. A newer form gives its own heading, and has no
    # sentence under it.
    def error_messages_for(object_name, object:, heading: nil)
      count = object.errors.count
      return "" if count.zero?

      return content_tag(:div, content_tag(:h2, heading) + error_list(object), id: "errorExplanation", class: "errorExplanation") if heading

      model = I18n.t(object_name, scope: %i[activerecord models], count: 1, default: object_name.to_s.tr("_", " "))
      content_tag(:div, content_tag(:h2, t("radiant_membership_manager.error_messages.header", count:, model:)) +
                        content_tag(:p, t("radiant_membership_manager.error_messages.body")) + error_list(object),
                  id: "errorExplanation", class: "errorExplanation")
    end

    def error_list(object) = content_tag(:ul, safe_join(object.errors.full_messages.map { content_tag(:li, _1) }))

    def organisation = RadiantMembershipManager.organisation

    # Member-facing text from the locale, with the organisation's details.
    def mt(key, **values) = t("radiant_membership_manager.#{key}", **organisation.interpolations, **values)

    # The newsletter boxes ticked on a form.
    def ticked_newsletter_boxes
      keys = NewsletterChoices::FORMS.values.flatten.uniq
      Array(params[:newsletter_boxes]).filter_map { |key| keys.find { _1.to_s == key.to_s } }
    end

    # A newsletter box's label: its group's name, and the organisation's.
    def newsletter_box_label(box)
      mt("newsletter_boxes.#{box.key}", group: RadiantReader::Group.find_by(id: box.group_id)&.name.to_s)
    end
  end
end
