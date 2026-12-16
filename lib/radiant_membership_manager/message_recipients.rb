require "date"

module RadiantMembershipManager
  # Who a message goes to, for the delivery options the membership manager
  # adds to the reader extension's message page (Everyone, Selected groups
  # and the rest stay in reader). Ported unchanged, apart from the
  # newsletter group, from:
  #
  # - "Selected groups who are subscribed to newsletter", which NZFFA added
  #   to its fork of the reader extension in 2013 with group 211 in the
  #   code: now the newsletter group setting, as Dean decided;
  # - NZFFA's three options (Nzffa::MessagesControllerExtension, bf0b6f3;
  #   the same on Specialty Timbers' production branch), which depend on
  #   subscriptions.
  #
  # The engine shows the options, saves the delivery and sends the message.
  class MessageRecipients
    # The options, by the names the old message page sent, in its order.
    OPTIONS = %w[newsletter_and_selected_groups selected_groups_current_members_only
                 selected_groups_including_non_renewed selected_groups_wo_disallowed_renewal_mails].freeze

    attr_reader :organisation

    def initialize(organisation:)
      @organisation = organisation
    end

    # The options to offer: the newsletter one needs the newsletter group,
    # and the non-renewed one the non-renewed members group.
    def options
      OPTIONS.select do |option|
        case option
        when "newsletter_and_selected_groups" then organisation.newsletter_group_id
        when "selected_groups_including_non_renewed" then organisation.non_renewed_members_group_id
        else true
        end
      end
    end

    # The readers (Reports::Subscriber) a message goes to, for an option,
    # the groups chosen and every reader (Members::Member, with their
    # subscriptions and each subscription's groups). As before, choosing
    # no groups sends to no one. In every option a reader in any chosen
    # group counts once:
    #
    # - subscribed to newsletter: who are also in the newsletter group;
    # - current members only: who have an active subscription;
    # - including non-renewed: those current members, then everyone in
    #   the non-renewed members group whose latest subscription had any of
    #   the chosen groups (whether or not they're still in one);
    # - without renewal opt-outs: who haven't opted out of renewal emails
    #   and haven't paid for a subscription for next year (one beginning
    #   next year and running to its end).
    def call(option, members, group_ids, on: Date.today)
      raise ArgumentError, "unknown delivery option: #{option}" unless options.include?(option)
      return [] if group_ids.empty?

      chosen = members.select { |m| m.reader.group_ids.intersect?(group_ids) }
      readers = case option
                when "newsletter_and_selected_groups"
                  chosen.select { |m| m.reader.group_ids.include?(organisation.newsletter_group_id) }
                when "selected_groups_current_members_only"
                  current(chosen, on)
                when "selected_groups_including_non_renewed"
                  current(chosen, on) + non_renewed(members, group_ids)
                when "selected_groups_wo_disallowed_renewal_mails"
                  chosen.reject { |m| m.reader.disallow_renewal_mails || paid_for_next_year?(m, on) }
                end
      readers.map(&:reader)
    end

    private

    def current(members, on) = members.select { |m| m.subscriptions.any? { |s| s.active?(on:) } }

    # In the non-renewed members group, by their latest subscription's
    # groups. (The old code failed if one of them had no subscription;
    # they're left out.)
    def non_renewed(members, group_ids)
      members.select do |m|
        latest = m.subscriptions.max_by(&:id)
        m.reader.group_ids.include?(organisation.non_renewed_members_group_id) && latest&.group_ids&.intersect?(group_ids)
      end
    end

    # The old Subscription.next_year_subscription_for: begins on or after
    # 1 January next year, expires on or after 31 December next year, not
    # cancelled, and its order paid after 1 January 2001. The old query
    # compared the end date with 23:59:59 on that day, which MySQL counts
    # as later, so it never found one; Dean Satchell decided (17 December
    # 2026) that the check should work, as here.
    def paid_for_next_year?(member, on)
      year = on.year + 1
      member.subscriptions.any? { |s| s.paid? && s.begins_on >= Date.new(year, 1, 1) && s.expires_on >= Date.new(year, 12, 31) }
    end
  end
end
