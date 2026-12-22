# A message a branch admin writes to their group is kept with the reader
# extension's messages. These say which reader wrote it, for which group,
# and which of the group's lists it goes to.
class AddBranchMessages < ActiveRecord::Migration[7.0]
  def up
    { branch_author_id: :integer, branch_group_id: :integer, branch_list: :string }.each do |column, type|
      add_column :messages, column, type unless column_exists?(:messages, column)
    end
    add_index :messages, :branch_group_id unless index_exists?(:messages, :branch_group_id)
  end

  def down
    remove_index :messages, :branch_group_id
    %i[branch_author_id branch_group_id branch_list].each { remove_column :messages, _1 }
  end
end
