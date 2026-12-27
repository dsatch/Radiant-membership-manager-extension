require "rails/test_helper"

module RadiantMembershipManager
  # What a reader without both a first name and a surname is called (Dean,
  # 28 December 2026).
  class ReaderNamesTest < ActiveSupport::TestCase
    def person(**fields)
      made = RadiantReader::Reader.create!(forename: "Cy", surname: "Lee", email: "#{SecureRandom.hex(4)}@example.nz",
                                           password: "Pinewood7", password_confirmation: "Pinewood7",
                                           post_line1: "1 Road", post_city: "Rotorua", postcode: "3010")
      made.update_columns(fields)
      RadiantReader::Reader.find(made.id)
    end

    test "the first name and surname, when there are both" do
      assert_equal "Cy Lee", person(name: "Something Else").name
      assert_equal "Cy Lee", person(name: "Cy").name
    end

    test "or else the stored name, which saving them keeps" do
      { "Jan Dyk" => [nil, nil], "Office" => ["", nil], "Kim Moss" => [nil, "Moss"] }.each do |stored, (forename, surname)|
        made = person(name: stored, forename:, surname:)
        assert_equal stored, made.name
        assert_equal stored, ReportData.subscriber(made).name
        2.times { made.assign_attributes(phone: SecureRandom.hex(2)); made.save!(validate: false) }
        assert_equal [stored, stored], [made.reload.name, made[:name]]
      end
    end

    test "or else whichever name there is" do
      assert_equal "Moss", person(name: nil, forename: nil, surname: "Moss").name
      assert_nil person(name: nil, forename: nil, surname: "").name
    end

    test "changing the first name and surname still changes the name" do
      made = person(name: "Office", forename: nil, surname: nil)
      made.update!(forename: "Ann", surname: "Hill")
      assert_equal ["Ann Hill", "Ann Hill"], [made.reload.name, made[:name]]
    end
  end
end
