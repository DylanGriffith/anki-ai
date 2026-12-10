class Deck < ApplicationRecord
  belongs_to :user
  has_many :note_types, dependent: :destroy
  has_many :notes, dependent: :destroy
  has_many :cards, dependent: :destroy
  has_many :media_files, dependent: :destroy
  has_many :deck_imports, dependent: :nullify
  # The AI generation that built this deck (nil for imported decks); it goes
  # with the deck — otherwise the deck_id foreign key blocks deck.destroy!.
  has_many :ai_generations, class_name: "Ai::Generation", dependent: :destroy

  enum :visibility, { private: 0, public: 1 }, prefix: :is

  # HTTP deletion is a tombstone followed by DeckDeletionJob. Keep tombstones
  # out of every normal deck/visibility query; cleanup uses with_deleted.
  default_scope { where(deleted_at: nil) }
  scope :with_deleted, -> { unscope(where: :deleted_at) }
  scope :deleted, -> { with_deleted.where.not(deleted_at: nil) }

  validates :name, presence: true, uniqueness: { scope: :user_id, conditions: -> { where(deleted_at: nil) } }
  validates :new_per_day, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 9999 }
  validates :reviews_per_day, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 9999 }

  scope :visible_to, ->(user) {
    where(visibility: :public).or(where(user: user))
  }

  def editable_by?(user)
    user_id == user.id
  end

  def deleted?
    deleted_at.present?
  end

  def mark_deleted!
    update!(deleted_at: Time.current)
  end
end
