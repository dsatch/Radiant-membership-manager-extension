# The page a branch admin includes in a message, and, once it's sent, the
# page as it was in the email, so the message stays as people got it.
class AddPagesToBranchMessages < ActiveRecord::Migration[7.0]
  def up
    add_column :messages, :branch_page_id, :integer unless column_exists?(:messages, :branch_page_id)
    add_column :messages, :branch_page_html, :text, limit: 16.megabytes - 1 unless column_exists?(:messages, :branch_page_html)
  end

  def down = %i[branch_page_id branch_page_html].each { remove_column :messages, _1 }
end
