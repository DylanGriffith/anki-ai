# Removes a deck that has already been hidden with Deck#mark_deleted!. Each
# statement handles a bounded batch, so a large deck does not turn into one
# giant DELETE or a long web request. The job is safe to run again: deleted
# rows are simply absent on the next pass, and the final deck delete is a no-op
# when the tombstone has already been removed.
class DeckDeletionJob < ApplicationJob
  queue_as :default

  BATCH_SIZE = 500

  def perform(deck_id)
    deck = Deck.with_deleted.find_by(id: deck_id)
    return unless deck&.deleted?

    card_ids = Card.where(deck_id: deck.id).select(:id)
    delete_in_batches(ReviewLog.where(card_id: card_ids))
    delete_in_batches(CardState.where(card_id: card_ids))
    delete_in_batches(Card.where(deck_id: deck.id))
    delete_in_batches(Note.where(deck_id: deck.id))
    delete_in_batches(NoteType.where(deck_id: deck.id))
    delete_in_batches(Ai::Generation.where(deck_id: deck.id))
    nullify_imports_in_batches(deck.id)
    delete_media_in_batches(deck.id)

    # All associations have been handled above. Avoid invoking the normal
    # dependent: :destroy cascade here, which would defeat the batching.
    deck.delete
  end

  private

  def delete_in_batches(scope)
    loop do
      ids = scope.order(:id).limit(BATCH_SIZE).pluck(:id)
      break if ids.empty?

      scope.klass.where(id: ids).delete_all
    end
  end

  def nullify_imports_in_batches(deck_id)
    loop do
      ids = DeckImport.where(deck_id: deck_id).order(:id).limit(BATCH_SIZE).pluck(:id)
      break if ids.empty?

      DeckImport.where(id: ids).update_all(deck_id: nil, updated_at: Time.current)
    end
  end

  def delete_media_in_batches(deck_id)
    loop do
      media_files = MediaFile.where(deck_id: deck_id).order(:id).limit(BATCH_SIZE)
                             .includes(file_attachment: :blob).to_a
      break if media_files.empty?

      # Purge blobs in the worker, not in the web process and not via one
      # ActiveStorage job per file. If the worker dies after a purge but before
      # the row delete, the next pass simply finds an unattached media row.
      media_files.each { |media| media.file.purge if media.file.attached? }
      MediaFile.where(id: media_files.map(&:id)).delete_all
    end
  end
end
