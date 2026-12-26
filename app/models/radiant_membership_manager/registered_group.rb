module RadiantMembershipManager
  # The Registered group (membership.non_members_group_id): everyone with
  # an account who isn't a member yet (Dean, 26 December 2026). New readers
  # are put in it, however they're registered, and leave it as they join
  # the members group or any group below it, however that's done. People
  # whose membership lapses don't come back to it.
  #
  # Someone registering themselves joins it, and the newsletter if they
  # left its box ticked, when they confirm their email address. Until then
  # the reader's newsletter_on_confirming remembers the box; it's nil for
  # everyone else, whose groups confirming leaves alone.
  module RegisteredGroup
    module_function

    def id = RadiantMembershipManager.organisation.non_members_group_id

    # Puts a new reader in it, unless they've been put in the members group
    # or among those who've left.
    def add(reader)
      return unless id && RadiantReader::Group.exists?(id) && !member?(reader.reload) && !left?(reader)

      reader.group_ids |= [id]
    end

    def left?(reader)
      organisation = RadiantMembershipManager.organisation
      reader.group_ids.intersect?([organisation.past_members_group_id, organisation.non_renewed_members_group_id,
                                   organisation.resigned_group_id].compact)
    end

    # Whether a reader is in the members group or one below it, other than
    # as a friend.
    def member?(reader) = reader.groups.any? { member_group?(_1) }

    def member_group?(group)
      members = RadiantMembershipManager.organisation.members_group_id
      !members.nil? && !group.friends? && [group.id, *group.ancestor_ids].include?(members)
    end

    # On RadiantReader::Membership: nobody is in both, whichever they're
    # put in last.
    module Memberships
      extend ActiveSupport::Concern

      included { after_create :leave_registered }

      private

      def leave_registered
        registered = RegisteredGroup.id
        return unless registered && group && reader_id
        return unless RegisteredGroup.member_group?(group) || (group.id == registered && RegisteredGroup.member?(RadiantReader::Reader.find(reader_id)))

        self.class.where(reader_id:, group_id: registered).delete_all
      end
    end

    # On RadiantReader::Reader: confirming the address of someone who
    # registered themselves.
    module Confirming
      def activate!
        unless newsletter_on_confirming.nil?
          newsletter = RadiantMembershipManager.organisation.newsletter_group_id if newsletter_on_confirming
          self.newsletter_on_confirming = nil
          self.group_ids |= [newsletter, *(RegisteredGroup.id unless RegisteredGroup.member?(self))].compact.select { RadiantReader::Group.exists?(_1) }
        end
        super
      end
    end
  end
end
