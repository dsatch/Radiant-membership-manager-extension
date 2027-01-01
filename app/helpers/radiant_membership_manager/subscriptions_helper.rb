module RadiantMembershipManager
  # What the subscription pages' views need from the organisation's prices.
  module SubscriptionsHelper
    def level_name(key) = pricing.levels.find(key.to_s)&.name || key

    # The subscription group sections: [heading, groups], split into
    # groups that are their own heading (asked as yes or no, such as a
    # marketplace) and headings with groups under them (branches).
    def own_heading_sections = group_sections.select { |heading, groups| groups.map(&:id) == [heading.id] }
    def shared_heading_sections = group_sections.reject { |heading, groups| groups.map(&:id) == [heading.id] }

    def group_sections = pricing.subscription_groups ? pricing.subscription_groups.sections : []

    def group_levy(group)
      record = pricing.subscription_groups&.find { _1.group_id == group.id }
      record && number_to_currency(record.annual_levy, precision: 0)
    end

    # Group ids in the form's order, for the main group's menu.
    def chosen_in_form_order(ids)
      order = group_sections.flat_map { |_heading, groups| groups.map(&:id) }
      ids.sort_by { order.index(_1) || order.size }
    end

    def group_description(group) = RadiantReader::Group.find_by(id: group.id)&.description.presence

    # Not group_name, which the conference extension's pages use for a group.
    def main_group_name(id) = pricing.tree.find(id.to_i)&.name

    def magazine_tier_name(key) = pricing.magazine&.tier_for(key)&.name

    # The form's surcharge line label, such as "2.3% Credit Card Surcharge:".
    def surcharge_label = mt("subscription_form.surcharge")

    def tax_free?(subscription)
      tier = pricing.magazine&.tier_for(subscription.magazine_tier)
      tier ? tier.tax_free : false
    end

    # The organisation's letterhead, as the donation receipt prints it.
    def invoice_letterhead
      o = organisation
      contact = [(mt("donations.receipt.phone", phone: o.phone) if o.phone), (mt("donations.receipt.fax", fax: o.fax) if o.fax),
                 o.contact_email, o.website.sub(%r{\Ahttps?://}, "").chomp("/"),
                 (mt("receipt.tax_number") if o.tax_number)].compact
      { name: o.name, address: o.postal_address_lines, contact: }
    end

    # The notes printed on a reader's invoice for their special cases, those
    # that count on the day the subscription begins.
    def print_notes(reader, subscription) = reader.special_case_ticks_on(subscription.begins_on).flat_map(&:notes)
  end
end
