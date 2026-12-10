# A persisted request to import an Anki archive. The archive is attached so
# the web request can finish before the potentially lengthy extraction and
# media import begins. The resulting deck is published on this record when
# the job completes.
class DeckImport < ApplicationRecord
  belongs_to :user
  belongs_to :deck, optional: true
  has_one_attached :archive, dependent: :purge_later

  enum :status, { pending: 0, running: 1, done: 2, failed: 3 }

  validates :filename, presence: true

  scope :recent_first, -> { order(created_at: :desc, id: :desc) }
  scope :active, -> { where(status: %i[pending running]) }

  def finished?
    done? || failed?
  end
end
