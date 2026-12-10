require "test_helper"

class DeckDeletionJobTest < ActiveSupport::TestCase
  setup do
    @user = build_user("delete-job")
    @deck = @user.decks.create!(name: "Delete me")
    note_type = @deck.note_types.create!(
      name: "Basic", field_names: %w[Front Back],
      templates: [ { "name" => "Card 1", "front" => "{{Front}}", "back" => "{{Back}}" } ]
    )
    @cards = 3.times.map do |i|
      note = @deck.notes.create!(note_type: note_type, fields: [ "front#{i}", "back#{i}" ], guid: "delete-#{i}")
      note.cards.create!(deck: @deck, template_ord: 0, position: i + 1)
    end
    @cards.each do |card|
      @user.card_states.create!(card: card, state: :new)
      @user.review_logs.create!(card: card, rating: 3, reviewed_at: Time.current)
    end

    @media = @deck.media_files.create!(filename: "sound.mp3", content_type: "audio/mpeg")
    @media.file.attach(io: StringIO.new("audio bytes"), filename: "sound.mp3", content_type: "audio/mpeg")
    @deck.media_files.create!(filename: "no-attachment.mp3", content_type: "audio/mpeg")
    @blob_path = @media.file.blob.service.path_for(@media.file.blob.key)
    @generation = Ai::Generation.create!(user: @user, deck: @deck, model: "fake", prompt: "delete")
    @deck_import = @user.deck_imports.create!(filename: "old.apkg", deck: @deck)
    @other_deck = @user.decks.create!(name: "Keep me")
  end

  test "removes all dependent data in the background and is safe to redeliver" do
    @deck.mark_deleted!

    DeckDeletionJob.perform_now(@deck.id)

    assert_not Deck.with_deleted.exists?(@deck.id)
    assert_empty Card.where(deck_id: @deck.id)
    assert_empty Note.where(deck_id: @deck.id)
    assert_empty NoteType.where(deck_id: @deck.id)
    assert_empty CardState.where(card_id: @cards.map(&:id))
    assert_empty ReviewLog.where(card_id: @cards.map(&:id))
    assert_empty MediaFile.where(deck_id: @deck.id)
    assert_empty Ai::Generation.where(deck_id: @deck.id)
    assert_nil @deck_import.reload.deck_id
    assert_not File.exist?(@blob_path)
    assert Deck.exists?(@other_deck.id)

    # A duplicate delivery after the tombstone was removed is harmless.
    assert_nothing_raised { DeckDeletionJob.perform_now(@deck.id) }
  end

  test "does not delete a deck that has not been tombstoned" do
    DeckDeletionJob.perform_now(@deck.id)

    assert Deck.exists?(@deck.id)
    assert_equal 3, @deck.cards.count
  end
end
