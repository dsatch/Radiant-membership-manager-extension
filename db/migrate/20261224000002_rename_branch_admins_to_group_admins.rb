# Branch admins are called group admins (Dean, 24 December 2026), as not
# every organisation's groups are branches. A page's old field is renamed
# in each site's cutover, page by page.
class RenameBranchAdminsToGroupAdmins < ActiveRecord::Migration[7.0]
  COLUMNS = { branch_author_id: :group_admin_author_id, branch_group_id: :group_admin_group_id, branch_list: :group_admin_list,
              branch_page_id: :group_admin_page_id, branch_page_html: :group_admin_page_html }.freeze

  # Renaming a column renames its index too.
  def change = COLUMNS.each { |old, new| rename_column :messages, old, new }
end
