require "test_helper"

class DeckDeletionTest < ActionDispatch::IntegrationTest
  test "hides the deck immediately and enqueues cleanup" do
    user = build_user("delete-controller")
    deck = user.decks.create!(name: "Delete from UI")
    post login_path, params: { name: user.name, password: "password123" }
    enqueued = []
    original_enqueue = DeckDeletionJob.method(:perform_later)
    DeckDeletionJob.define_singleton_method(:perform_later) { |id| enqueued << id }

    begin
      delete deck_path(deck)
    ensure
      DeckDeletionJob.define_singleton_method(:perform_later, original_enqueue)
    end

    assert_redirected_to decks_path
    assert_equal [ deck.id ], enqueued
    assert Deck.with_deleted.find(deck.id).deleted?
    assert_not Deck.exists?(deck.id)
    get deck_path(deck)
    assert_response :not_found
    get decks_path
    assert_no_match(/Delete from UI/, @response.body)
  end
end
