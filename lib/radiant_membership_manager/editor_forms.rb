module RadiantMembershipManager
  # What this adds to the page editor's "Add from the site" menu, if the CKEditor
  # extension is installed. The words are in the locale file, under site_forms.
  module EditorForms
    def self.add(editor = defined?(::RadiantCkEditorFilter) && ::RadiantCkEditorFilter)
      return unless editor.respond_to?(:form)

      editor.list("officers") { SettingTags.roles.map { [_1, _1.humanize] } }
      officer(editor)
      fees(editor)
      tags(editor) if editor.respond_to?(:tag)
    end

    # What its tags do, for the outline of tags inside tags. The words are under
    # site_tags.
    def self.tags(editor)
      editor.tag "%{role}:reader", words: "site_tags.officer", job: :go, in: :group, to: :person, fields: { role: { type: :name, list: "officers" } }
      editor.tag "group:levy", job: :show, in: :group, write: "levy"
      editor.tag "group:if_levy", job: :if, in: :group, write: "if_levy", opposite: true
      %w[membership_levels membership_charges].each do |list|
        editor.tag "#{list}:each", job: :each, to: list.to_sym
        %w[name price description].each do |detail|
          editor.tag "#{list}:each:#{detail}", job: :show, in: list.to_sym, write: detail, words: "site_tags.membership_#{detail}"
        end
      end
    end

    # The officer's tag has to be inside a group's.
    def self.officer(editor)
      editor.form "officer", group: :people, needs: %w[group reader:phone],
        fields: {
          role: { type: :menu, list: "officers" },
          group: { type: :menu, list: "groups" },
          show: { type: :ticks, start: %w[name], required: true, join: "<br />\n", several: "\n<p>%{ticked}</p>\n",
                  options: { name: "<r:name />", phone: "<r:phone />", email: "<r:email />" } }
        },
        warn: { show: %w[phone email] },
        code: '<r:group id="%{group}"><r:%{role}:reader>%{show}</r:%{role}:reader></r:group>'
    end

    def self.fees(editor)
      list = ->(tag, more = "") { "<ul>\n<r:#{tag}:each>\n  <li><r:name />: <r:price />#{more}</li>\n</r:#{tag}:each>\n</ul>" }
      editor.form "membership_fees", group: :people, needs: "membership_levels:each",
        fields: {
          what: { type: :choice, options: { levels: list.("membership_levels", "%{about}"), charges: list.("membership_charges"),
                                            levy: '<r:group id="%{group}"><r:levy /></r:group>' } },
          about: { type: :ticks, options: { description: "<br /><r:description />" } },
          group: { type: :menu, list: "groups" }
        },
        code: "%{what}"
    end
  end
end
