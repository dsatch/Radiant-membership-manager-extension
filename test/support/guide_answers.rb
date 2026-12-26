# The guided setup's third part answered with as little as it takes, for the
# tests of the parts before it. It can be answered before its turn.
module GuideAnswers
  GUIDE = "/admin/readers/setup/guide".freeze

  def a_layout_and_emails
    Layout.create!(name: "Main", content: %(<r:content /><r:content part="signals" />)) unless Layout.exists?(name: "Main")
    RadiantMembershipManager::SetupEmails::FUNCTIONS.each do |function_id|
      RadiantReader::Message.functional(function_id) || RadiantReader::Message.create!(subject: function_id, body: "Hello", function_id:)
    end
  end

  # As a site has it that was set up some time ago.
  def already_settled
    a_layout_and_emails
    Radiant::Config["reader.layout"] = "Main"
    Radiant::Config["membership.non_members_group_id"] = RadiantReader::Group.create!(name: "Registered").id.to_s
  end

  def the_rest
    a_layout_and_emails
    { "newsletter" => { has_newsletter: "no" }, "magazine" => { has_magazine: "no" }, "paying" => { pay_by: "later" },
      "tax" => { taxed: "no", currency: "NZD" }, "donations" => { has_donations: "no" }, "layout" => { layout: "Main" } }.each do |question, params|
      put "#{GUIDE}/#{question}", params: { go: "next", **params }
    end
  end
end
