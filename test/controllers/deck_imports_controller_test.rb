require "test_helper"

class DeckImportsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = build_user("import-status")
    post login_path, params: { name: @user.name, password: "password123" }
  end

  test "persists the upload and enqueues without importing in the request" do
    file = Tempfile.new([ "large", ".apkg" ])
    file.write("the job will process this later")
    file.flush
    enqueued = []

    original_enqueue = DeckImportJob.method(:perform_later)
    DeckImportJob.define_singleton_method(:perform_later) { |id| enqueued << id }
    begin
      post import_decks_path, params: {
        file: Rack::Test::UploadedFile.new(file.path, "application/zip")
      }
    ensure
      DeckImportJob.define_singleton_method(:perform_later, original_enqueue)
    end

    deck_import = @user.deck_imports.sole
    assert_equal [ deck_import.id ], enqueued
    assert deck_import.pending?
    assert deck_import.archive.attached?
    assert_redirected_to deck_import_path(deck_import)
  ensure
    file&.close!
  end

  test "shows pending imports on the status page and deck list" do
    deck_import = @user.deck_imports.create!(filename: "large.apkg")

    get deck_import_path(deck_import)
    assert_response :success
    assert_select "[data-deck-import-status='pending']"
    assert_select "strong", text: "large.apkg"

    get decks_path
    assert_response :success
    assert_select "a[href='#{deck_import_path(deck_import)}']", text: "large.apkg"
  end

  test "does not expose another user's import" do
    other_import = build_user("other-import").deck_imports.create!(filename: "private.apkg")

    get deck_import_path(other_import)

    assert_response :not_found
  end
end
