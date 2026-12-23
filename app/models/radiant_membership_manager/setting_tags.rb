module RadiantMembershipManager
  # The Radius tags named by settings (see PageTags): name => block. The
  # settings are read a line at a time, not through Organisation, so a
  # page still shows while the other membership settings are unfinished.
  module SettingTags
    LINE = /^\s*([a-z][a-z0-9_]*)\s*=\s*(\d+)\s*$/
    # A role needn't have a reader group.
    ROLE = /^[ \t]*([a-z][a-z0-9_]*)[ \t]*(?:=[ \t]*\d+)?[ \t]*\r?$/

    module_function

    def definitions
      lists = named("membership.group_lists").reduce({}) { |all, (name, id)| all.merge(list_tags(name, id.to_i)) }
      roles.reduce(lists) { |all, role| all.merge(role_tags(role)) }
    end

    def roles = ::Radiant::Config["membership.group_roles"].to_s.scan(ROLE).flatten
    def named(key) = ::Radiant::Config[key].to_s.scan(LINE).to_h

    # A group's officer: the reader named by the role's field on the
    # group's home page, as the branch admin pages set it.
    def role_tags(role)
      kept = "membership_#{role}"
      { role => lambda { |tag|
          raise PageTags::TagError, "r:#{role} must be inside a group's tag, such as r:group" unless tag.locals.group

          holder = holder(tag.locals.group, role)
          tag.locals.public_send(:"#{kept}=", holder)
          tag.expand if holder
        },
        "#{role}:reader" => lambda { |tag|
          tag.locals.reader = tag.locals.public_send(kept)
          tag.expand
        } }
    end

    def holder(group, role)
      id = group.homepage_id && ::PageField.find_by(page_id: group.homepage_id, name: "#{role}_reader_id")&.content
      RadiantReader::Reader.find_by(id: id.to_i) if id.present?
    end

    # A list of the groups directly below one, and each of them. The one
    # tag's name is the list's in the singular: branches, branch.
    def list_tags(list, parent_id)
      one = list.singularize
      kept = "membership_#{one}"
      group_scope = lambda { |tag|
        tag.locals.group = tag.locals.public_send(kept)
        tag.expand
      }
      tags = { list => :expand.to_proc,
               "#{list}:each" => lambda { |tag|
                 order = RadiantReader::Tags.order(tag, RadiantReader::Group.column_names, "name", "asc")
                 groups = RadiantReader::Group.find_by(id: parent_id)&.children&.where(friends: false) || RadiantReader::Group.none
                 groups.reorder(Arel.sql(order)).map { |group|
                   tag.locals.public_send(:"#{kept}=", group)
                   tag.expand
                 }.join
               },
               "#{list}:each:group" => group_scope }
      return tags if one == list

      tags.merge(one => lambda { |tag|
        tag.locals.public_send(:"#{kept}=", RadiantReader::Group.find_by(id: tag.attr["id"])) if tag.attr["id"]
        tag.expand if tag.locals.public_send(kept)
      }, "#{one}:group" => group_scope)
    end
  end
end
