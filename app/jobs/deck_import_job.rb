# Imports an archive outside the web request. Expected import failures are
# recorded on DeckImport so the polling UI can show them; the job itself does
# not repeatedly retry a malformed archive or a duplicate deck name.
class DeckImportJob < ApplicationJob
  queue_as :default

  def perform(deck_import_id)
    deck_import = DeckImport.find_by(id: deck_import_id)
    return unless deck_import
    return if deck_import.done?

    deck_import.update!(status: :running, started_at: Time.current,
                        finished_at: nil, error: nil)
    raise Anki::Apkg::Error, "the uploaded archive is no longer available" unless deck_import.archive.attached?

    deck = deck_import.archive.blob.open do |file|
      Decks::Import.call(deck_import.user, file.path, name: deck_import.name)
    end
    deck_import.update!(deck: deck, status: :done, finished_at: Time.current)

    # The imported media now lives in Active Storage; don't retain a second
    # copy of the archive. Failed imports keep it for diagnosis/retry.
    begin
      deck_import.archive.purge_later
    rescue StandardError => e
      Rails.logger.warn("Could not purge archive for deck import #{deck_import.id}: #{e.message}")
    end
  rescue Decks::Import::DuplicateNameError => e
    fail_import(deck_import, "Import failed: #{e.message}")
  rescue ActiveRecord::RecordInvalid => e
    fail_import(deck_import, record_error(e))
  rescue Anki::Apkg::Error => e
    fail_import(deck_import, "Import failed: #{e.message}")
  rescue StandardError => e
    Rails.logger.error("Deck import #{deck_import_id} failed: #{e.class}: #{e.message}")
    Rails.logger.error(e.backtrace.join("\n")) if e.backtrace
    fail_import(deck_import, "Import failed unexpectedly. Please try again.")
  end

  private

  def fail_import(deck_import, message)
    return unless deck_import

    deck_import.update!(status: :failed, error: message, finished_at: Time.current)
  end

  def record_error(error)
    record = error.record
    if record.is_a?(Deck) && record.errors[:name].any?
      "Import failed: you already have a deck named “#{record.name}”. Import again with a different name."
    else
      "Import failed: #{record.errors.full_messages.to_sentence}"
    end
  end
end
