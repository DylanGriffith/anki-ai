class AddNewCardsIgnoreReviewLimitToDecks < ActiveRecord::Migration[8.1]
  def change
    add_column :decks, :new_cards_ignore_review_limit, :boolean, default: false, null: false
  end
end
