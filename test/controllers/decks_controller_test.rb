require "test_helper"

class DecksControllerTest < ActionDispatch::IntegrationTest
  test "the deck checkbox controls whether new cards can be studied at the review limit" do
    user = build_user
    post login_path, params: { name: user.name, password: "password123" }
    post decks_path, params: { deck: { name: "Vocabulary", reviews_per_day: 0 } }
    deck = user.decks.sole
    note_type = deck.note_types.create!(
      name: "Basic", field_names: %w[Front Back],
      templates: [ { "name" => "Card 1", "front" => "{{Front}}", "back" => "{{Back}}" } ]
    )
    note = deck.notes.create!(note_type: note_type, fields: %w[bonjour hello], guid: "vocab-1")
    Cards::Generate.call(note, position: 1)

    get edit_deck_path(deck)
    assert_select "input[type=checkbox][name='deck[new_cards_ignore_review_limit]']:not([checked])"
    get study_deck_path(deck)
    assert_select "script#study-session-data", count: 0

    patch deck_path(deck), params: { deck: { new_cards_ignore_review_limit: "1" } }
    assert_redirected_to deck_path(deck)
    get edit_deck_path(deck)
    assert_select "input[type=checkbox][name='deck[new_cards_ignore_review_limit]'][checked]"
    get study_deck_path(deck)
    assert_select "script#study-session-data"

    patch deck_path(deck), params: { deck: { new_cards_ignore_review_limit: "0" } }
    assert_redirected_to deck_path(deck)
    get study_deck_path(deck)
    assert_select "script#study-session-data", count: 0
  end
end
