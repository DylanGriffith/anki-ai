class CreateDeckImports < ActiveRecord::Migration[8.1]
  def change
    create_table :deck_imports do |t|
      t.references :user, null: false, foreign_key: true
      t.references :deck, null: true, foreign_key: { on_delete: :nullify }
      t.string :filename, null: false
      t.string :name
      t.integer :status, null: false, default: 0
      t.text :error
      t.datetime :started_at
      t.datetime :finished_at
      t.timestamps
    end

    add_index :deck_imports, [ :user_id, :status ]
  end
end
