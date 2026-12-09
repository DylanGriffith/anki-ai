module Reviewing
  # Builds the study queue for a (deck, user): due learning/relearning/review
  # cards (by due) and new cards (by position) are randomly interleaved,
  # respecting the deck's daily limits. Relative order is preserved within each
  # group, so the oldest due card and the next-position new card still come
  # first in their own groups. New cards may have no card_state row yet
  # (created lazily on first review); those count as new.
  class QueueBuilder
    def self.call(user:, deck:, now: Time.now.utc, rng: Random.new)
      new(user: user, deck: deck, now: now, rng: rng).call
    end

    attr_reader :counts

    def initialize(user:, deck:, now:, rng:)
      @user = user
      @deck = deck
      @now = now
      @rng = rng
    end

    def call
      reviews_done = ReviewLog.where(user: @user)
                              .where(card: @deck.cards)
                              .where("reviewed_at >= ?", day_start).count
      new_done = ReviewLog.where(user: @user)
                          .where(card: @deck.cards)
                          .where("reviewed_at >= ?", day_start)
                          .where.not(card_id: reviewed_earlier_card_ids)
                          .distinct.count(:card_id)

      review_budget = [ @deck.reviews_per_day - reviews_done, 0 ].max
      new_budget = [ @deck.new_per_day - new_done, 0 ].max

      due_cards = due_states.order(:due).limit(review_budget).map(&:card)
      unless @deck.new_cards_ignore_review_limit?
        new_budget = [ new_budget, review_budget - due_cards.size ].min
      end
      new_cards = new_queue.limit(new_budget).to_a

      @counts = {
        due_now: due_states.count,
        due_learning_future: future_learning_count,
        new_remaining: new_cards.size,
        reviews_done_today: reviews_done,
        new_done_today: new_done,
        next_due_at: next_due_at
      }

      { cards: interleave_cards(due_cards, new_cards), counts: @counts }
    end

    private

    def day_start
      @now.beginning_of_day
    end

    # Randomly choose the next card group, weighted by how many cards remain
    # in each. Every interleaving of the two groups is therefore equally likely
    # while each group keeps its due/position order.
    def interleave_cards(due_cards, new_cards)
      due = due_cards.dup
      new = new_cards.dup
      queue = []

      until due.empty? && new.empty?
        next_from_due = @rng.rand(due.size + new.size) < due.size
        queue << (next_from_due ? due.shift : new.shift)
      end

      queue
    end

    # Due learning/relearning/review states for this user in this deck.
    def due_states
      CardState.joins(:card)
               .where(user: @user, card: { deck_id: @deck.id })
               .where(state: [ :learning, :relearning, :review ])
               .where("card_states.due <= ?", @now)
               .where(card: { suspended: false })
    end

    def future_learning_count
      CardState.joins(:card)
               .where(user: @user, card: { deck_id: @deck.id })
               .where(state: [ :learning, :relearning ])
               .where("card_states.due > ?", @now)
               .where(card: { suspended: false })
               .count
    end

    # New cards (state new or no state row), ordered by position.
    def new_queue
      Card.where(deck_id: @deck.id, suspended: false)
          .where.not(id: non_new_card_ids)
          .order(:position, :id)
    end

    # Cards this user has already introduced (any non-new state).
    def non_new_card_ids
      CardState.joins(:card)
               .where(user: @user, card: { deck_id: @deck.id })
               .where.not(state: :new)
               .select(:card_id)
    end

    # Earliest upcoming due time among non-new states (for the waiting screen).
    def next_due_at
      CardState.joins(:card)
               .where(user: @user, card: { deck_id: @deck.id })
               .where(state: [ :learning, :relearning, :review ])
               .where("card_states.due > ?", @now)
               .minimum(:due)
    end

    # Cards the user had already reviewed before today (for new-done counting).
    def reviewed_earlier_card_ids
      ReviewLog.where(user: @user)
               .where(card: @deck.cards)
               .where("reviewed_at < ?", day_start)
               .distinct.select(:card_id)
    end
  end
end
