module RadiantMembershipManager
  # A page a branch admin includes in a message to their group, such as a
  # newsletter (Dean, 22 December 2026): the page's title and body, and a
  # link to read it on the website.
  module IncludedPage
    # Nothing in an email runs these, and the page on the website has them.
    LEFT_OUT = "script, iframe, object, embed, noscript, template".freeze
    LINKS = %w[href src poster background].freeze

    module_function

    # The pages a group's message can include, newest first: published
    # ones at or below its home page, or below a page that belongs to it
    # (with the page permissions extension), that the group's members may
    # see. So a page for some other group, such as the committee's, isn't
    # offered. friends: the group's friends group, for a message to them:
    # the pages they may see, in place of the members'.
    def offered(group, friends: nil)
      parents = ::Page.pluck(:id, :parent_id).to_h
      restrictions = RadiantReader::Permission.where(permitted_type: ::Page.polymorphic_name).pluck(:permitted_id, :group_id)
                                              .each_with_object({}) { |(page, id), all| (all[page] ||= []) << id }
      tops, member_ids = own_page_ids(group), (friends ? [friends.id] : member_group_ids(group))
      ids = parents.keys.select do |id|
        chain = chain(id, parents)
        chain.intersect?(tops) && RadiantReader::Permissions.page_visible?(chain.map { restrictions.fetch(_1, []) }, member_ids)
      end
      ::Page.where(id: ids, status_id: ::Status[:published].id, virtual: false).reorder(published_at: :desc, id: :desc)
    end

    def find(group, id, friends: nil) = (offered(group, friends:).find_by(id:) if id.present?)

    # The page as it goes in the email, or nil if it can't be shown. It's
    # drawn as a visitor who isn't signed in would see it, so nobody's own
    # details are in it. Radius tags are done by then: any left as text
    # are escaped, as the email is parsed for them again.
    def html(page, website:, link_text:)
      address = URI.join(website, page.path).to_s
      content = absolute(page.render_part(:body), address)
      "<h2>#{escape(page.title)}</h2>\n#{content}\n<p><a href=\"#{escape(address)}\">#{escape(link_text)}</a></p>"
        .gsub(%r{<(/?)(?=r:)}i, '&lt;\1')
    rescue StandardError => e
      Rails.logger.warn "Page #{page.id} couldn't be included in a message: #{e.class}: #{e.message}"
      nil
    end

    # Links and images with the website's address, which an email needs.
    def absolute(html, address)
      fragment = Nokogiri::HTML5.fragment(html)
      fragment.css(LEFT_OUT).remove
      fragment.css("*").each do |element|
        LINKS.each { |name| element[name] = full(element[name], address) if element[name] }
        element["srcset"] = element["srcset"].gsub(/(\A|,)(\s*)([^\s,]+)/) { "#{$1}#{$2}#{full($3, address)}" } if element["srcset"]
      end
      fragment.to_html
    end

    def full(link, address)
      link = link.strip
      link.match?(/\A[a-z][a-z0-9+.-]*:/i) ? link : URI.join(address, link.gsub(" ", "%20")).to_s
    rescue URI::Error
      link
    end

    def escape(text) = ERB::Util.html_escape(text.to_s.dup).to_str

    def own_page_ids(group)
      owned = ::Page.method_defined?(:owning_group) ? ::Page.where(group_id: group.id).ids : []
      [group.homepage_id, *owned].compact
    end

    # The groups someone in the group is in: it, those above it, and the
    # members group.
    def member_group_ids(group)
      [group.id, *group.ancestor_ids, RadiantMembershipManager.organisation.members_group_id].compact.map(&:to_i)
    end

    def chain(id, parents)
      list = []
      while id && !list.include?(id)
        list << id
        id = parents[id]
      end
      list
    end
  end
end
