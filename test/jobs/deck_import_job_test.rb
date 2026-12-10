require "test_helper"

class DeckImportJobTest < ActiveSupport::TestCase
  setup do
    @user = build_user("import-job")
  end

  test "imports the attached archive and marks the import done" do
    with_apkg(build_package, "job-success") do |path|
      deck_import = create_import(path)

      DeckImportJob.perform_now(deck_import.id)

      assert deck_import.reload.done?
      assert_equal "Job Deck", deck_import.deck.name
      assert_equal 1, deck_import.deck.cards.count
      assert_equal 1, deck_import.deck.media_files.count
      assert_not_nil deck_import.started_at
      assert_not_nil deck_import.finished_at
    end
  end

  test "records a friendly duplicate-name failure" do
    with_apkg(build_package, "job-duplicate") do |path|
      first = create_import(path)
      DeckImportJob.perform_now(first.id)
      second = create_import(path)

      DeckImportJob.perform_now(second.id)

      assert second.reload.failed?
      assert_equal "Import failed: you already have a deck named “Job Deck”. Import again with a different name.", second.error
      assert_equal 1, @user.decks.count
    end
  end

  test "records malformed archives without raising out of the job" do
    deck_import = @user.deck_imports.create!(filename: "bad.apkg")
    deck_import.archive.attach(io: StringIO.new("not a zip"), filename: "bad.apkg")

    DeckImportJob.perform_now(deck_import.id)

    assert deck_import.reload.failed?
    assert_match(/Import failed:/, deck_import.error)
    assert_equal 0, @user.decks.count
  end

  test "a missing archive is a visible failure" do
    deck_import = @user.deck_imports.create!(filename: "missing.apkg")

    DeckImportJob.perform_now(deck_import.id)

    assert deck_import.reload.failed?
    assert_match(/no longer available/, deck_import.error)
  end

  test "re-running a completed import is a no-op" do
    with_apkg(build_package, "job-rerun") do |path|
      deck_import = create_import(path)
      DeckImportJob.perform_now(deck_import.id)
      deck = deck_import.reload.deck

      DeckImportJob.perform_now(deck_import.id)

      assert_equal deck, deck_import.reload.deck
      assert_equal 1, @user.decks.count
    end
  end

  private

  def build_package
    AnkiApkgBuilder.new
      .add_model(id: 1600000000001, name: "Basic", fields: %w[Front Back Audio],
                 templates: [ { name: "Card 1", front: "{{Front}}",
                                back: "{{FrontSide}}<hr>{{Back}}{{Audio}}" } ])
      .add_deck(id: 1650000000001, name: "Job Deck")
      .add_note(id: 1600000000101, guid: "job-note", mid: 1600000000001,
                fields: [ "hello", "bonjour", "[sound:word.mp3]" ])
      .add_card(id: 1600000000201, nid: 1600000000101, did: 1650000000001, due: 1)
      .add_media("word.mp3", "fake-mp3-bytes")
  end

  def create_import(path)
    deck_import = @user.deck_imports.create!(filename: "job.apkg")
    File.open(path, "rb") do |io|
      deck_import.archive.attach(io: io, filename: "job.apkg", content_type: "application/zip")
    end
    deck_import
  end
end
