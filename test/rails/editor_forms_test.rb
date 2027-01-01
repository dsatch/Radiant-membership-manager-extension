require_relative "../support/group_admin_pages"

# What this adds to the page editor's "Add from the site" menu.
class EditorFormsTest < ActionDispatch::IntegrationTest
  include RadiantMembershipManager::GroupAdminPages

  # Stands in for the CKEditor extension, which isn't loaded with its forms here.
  class Editor
    attr_reader :forms, :lists, :tags

    def initialize = (@forms, @lists, @tags = {}, {}, {})
    def form(name, **given) = @forms[name] = given
    def list(name, &block) = @lists[name] = block
    def tag(name, **given) = @tags[name] = given
  end

  def editor = @editor ||= Editor.new.tap { RadiantMembershipManager::EditorForms.add(_1) }

  def assert_worded(name)
    words, fields = I18n.t("site_forms.#{name}"), editor.forms[name][:fields]
    assert words.values_at(:name, :about, :said).all?(String), name
    assert_equal fields.keys.sort, words[:fields].keys.sort
    fields.each { |key, field| assert_equal field[:options].keys.sort, words[:fields][key][:options].keys.sort, key if field[:options] }
  end

  setup { settings("membership.group_roles" => "secretary = 1\nnewsletter_editor") }

  test "an officer's details and the membership fees are worded, and the officers are the site's" do
    %w[officer membership_fees].each { assert_worded(_1) }
    assert_equal [%w[secretary Secretary], ["newsletter_editor", "Newsletter editor"]], editor.lists["officers"].call
  end

  test "their code shows what they say" do
    PageField.find_or_initialize_by(page_id: @home.id, name: "secretary_reader_id").update!(content: @bo.id.to_s)
    group = RadiantReader::Group.create!(name: "With a secretary", homepage_id: @home.id)
    show = editor.forms["officer"][:fields][:show]
    fill = ->(shown) { format(editor.forms["officer"][:code].gsub(/%(?!\{)/, "%%"), group: group.id, role: "secretary", show: shown) }
    assert_equal @bo.name, @home.reload.send(:parse, fill.(show[:options][:name]))
    several = format(show[:several], ticked: show[:options].values_at(:name, :email).join(show[:join]))
    assert_equal "<p>#{@bo.name}<br />\n#{@bo.email}</p>", @home.send(:parse, fill.(several)).strip
    editor.forms["membership_fees"][:fields][:what][:options].each_value do |code|
      assert_no_match(/<strong>|r:/, @home.send(:parse, code.gsub("%{about}", "<br /><r:description />").gsub("%{group}", group.id.to_s)))
    end
  end

  test "its tags are worded for the outline, and the site has them" do
    names = Page.new.tags.map(&:to_s)
    assert editor.tags.any?
    editor.tags.each do |name, given|
      assert names.any? { _1.match?(/\A#{name.gsub(/%\{\w+\}/, "[^:]+")}\z/) }, name
      words = I18n.t(given[:words] || "site_tags.#{name.tr(":", "_")}")
      assert words.is_a?(Hash) && words.values_at(:name, :said).all?(String), name
      assert words[:said_not], name if given[:opposite]
      assert_equal given.fetch(:fields, {}).keys.sort, words.fetch(:fields, {}).keys.sort, name
    end
  end
end
