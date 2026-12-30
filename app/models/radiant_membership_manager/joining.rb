module RadiantMembershipManager
  # Where someone is in becoming a member, for their account page and the
  # pages they join and renew on (Dean, 26 December 2026).
  class Joining
    attr_reader :reader, :on, :organisation

    def initialize(reader, on: Date.current, organisation: RadiantMembershipManager.organisation)
      @reader, @on, @organisation = reader, on, organisation
    end

    # :unconfirmed  they haven't confirmed their email address
    # :invoice      they have a subscription to pay for (unpaid)
    # :member       they're a member
    # :renew        their subscription has ended, and they can renew it
    # :applied      their application hasn't been decided
    # :approved     it was approved, and they have yet to subscribe
    # :apply        they can join
    def state
      @state ||=
        if !reader.activated? then :unconfirmed
        elsif unpaid then :invoice
        elsif reader.has_active_subscription?(on) then :member
        elsif renewable then :renew
        elsif RegisteredGroup.member?(reader) then :member
        elsif application&.pending? then :applied
        elsif application&.waiting_to_subscribe? then :approved
        else :apply
        end
    end

    # The newest unpaid subscription that hasn't ended.
    def unpaid
      @unpaid ||= Subscription.where(reader_id: reader.id, cancelled_on: nil, expires_on: on..).newest_first
                              .find { |sub| sub.order && !sub.paid? && sub.order.amount.to_d.positive? }
    end

    # The paid subscription to renew: this year's or last year's. Someone
    # who has missed a whole year, or resigned, joins again.
    def renewable
      return @renewable if defined?(@renewable)

      last = Subscription.last_paid_subscription_for(reader)
      @renewable = (last if last && last.expires_on.year >= on.year - 1 && !reader.resigned?)
    end

    # The year they'd renew for: this one, or, once this year's is running,
    # the next, from July.
    def renewal_year = renewable && (reader.has_active_subscription?(on) ? Renewals.next_year(on) : on.year)

    # Whether they have that year's already, paid for or not.
    def renewed?
      year = renewal_year
      !year.nil? && Subscription.where(reader_id: reader.id, cancelled_on: nil, expires_on: Term.year(year).expires_on..).exists?
    end

    # Whether they're a member, or have been one.
    def been_member? = RegisteredGroup.member?(reader) || !Subscription.last_paid_subscription_for(reader).nil?

    def application = @application ||= MembershipApplication.latest_for(reader)

    # Whether they may choose a subscription and pay for it on the website:
    # always, unless they need approval first.
    def may_subscribe?
      organisation.take_payments? && (!organisation.approval? || !%i[unconfirmed applied apply].include?(state))
    end

    # An address the organisation needs and doesn't have. magazine: whether
    # they've chosen the magazine.
    def address_missing?(magazine: false)
      reader.address_missing? && (organisation.address_from_everyone? || (magazine && organisation.address_to_post_to?))
    end

    # The same, to renew the subscription they had.
    def address_missing_to_renew? = address_missing?(magazine: !renewable&.magazine_choice.nil?)
  end
end
