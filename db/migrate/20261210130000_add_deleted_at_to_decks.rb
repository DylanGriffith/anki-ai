class AddDeletedAtToDecks < ActiveRecord::Migration[8.1]
  def change
    add_column :decks, :deleted_at, :datetime
    add_index :decks, :deleted_at

    # A tombstoned deck must not prevent importing/creating a replacement with
    # the same name while its cleanup is still running.
    remove_index :decks, name: "index_decks_on_user_id_and_name"
    add_index :decks, [ :user_id, :name ], unique: true,
              where: "deleted_at IS NULL", name: "index_decks_on_user_id_and_name"
  end
end
