module RadiantMembershipManager
  # The text of a group admin's message, as it was typed: escaped, with
  # paragraphs, line breaks and links. Escaping covers Radius tags too,
  # since Radiant fills those in after the filter.
  class GroupAdminTextFilter < ::TextFilter
    self.filter_name = "Plain Text"
    description "Text shown as it's typed, with links made from web addresses. HTML and Radius tags aren't used."

    LINK = %r{https?://[^\s<>"]+[^\s<>"'.,;:!?)\]]}i

    def filter(text)
      paragraphs = text.to_s.gsub(/\r\n?/, "\n").strip.split(/\n{2,}/)
      paragraphs.map { |paragraph| "<p>#{linked(paragraph).gsub("\n", "<br>\n")}</p>" }.join("\n\n")
    end

    private

    def linked(text)
      html, rest = +"", text
      while (match = LINK.match(rest))
        url = escape(match[0])
        html << escape(match.pre_match) << %(<a href="#{url}">#{url}</a>)
        rest = match.post_match
      end
      html << escape(rest)
    end

    def escape(text) = ERB::Util.html_escape(text).to_str
  end
end
