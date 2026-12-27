module RadiantMembershipManager
  # Gives out member numbers, where the organisation has its own
  # (membership.own_member_numbers?). The last one is kept in the config
  # table, whose row is locked until the reader is saved, so two people
  # registering at once can't be given the same number, and nor can someone
  # who registers after the newest reader is deleted.
  module MemberNumbers
    KEY = "membership.last_member_number".freeze

    module_function

    def own? = ::Radiant::Config["membership.own_member_numbers?"].to_s == "true"

    # The next number: after the last one given, and any that's been typed.
    def next
      with_last do |row|
        highest = RadiantReader::Reader.unscoped.where.not(membership_id: nil).lock.maximum(:membership_id)
        number = [row.value.to_i, highest.to_i].max + 1
        row.update!(value: number.to_s)
        number
      end
    end

    # A deleted reader's number isn't given to anyone else.
    def keep(number)
      return unless number

      with_last { |row| row.update!(value: number.to_s) if number > row.value.to_i }
    end

    def with_last
      Settings::ConfigRow.transaction { yield Settings::ConfigRow.lock.find_or_create_by!(key: KEY) { _1.value = "0" } }
    end
  end
end
