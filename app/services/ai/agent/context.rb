module Ai
  module Agent
    # Mutable run state shared by the agent loop and the tool objects: the
    # generation, the deck under construction, the counters, and the small
    # operations both need (logging, the finish flag, queue positions, the
    # card limit). Tools are handed one of these — never the agent itself —
    # so they cannot reach the chat loop, the prompts or the client.
    class Context
      DEFAULT_CARD_LIMIT = 20

      attr_reader :generation, :user, :cards_added, :images_generated
      attr_accessor :deck

      def initialize(generation, require_deck_message:)
        @generation = generation
        @user = generation.user
        @require_deck_message = require_deck_message
        @cards_added = 0
        @images_generated = 0
        @finished = false
      end

      def card_limit
        @generation.card_limit || DEFAULT_CARD_LIMIT
      end

      def limit_reached?
        @cards_added >= card_limit
      end

      def cards_added!(count)
        @cards_added += count
      end

      def image_generated!
        @images_generated += 1
      end

      def finished?
        @finished
      end

      # Marks the generation done (also used by the automatic card-limit
      # stop, not just the finish tool).
      def finish!(summary:)
        @finished = true
        @generation.update!(status: :done, error: nil, finished_at: Time.now.utc)
        @generation.log!(type: "status", text: "finished", summary: summary.to_s)
      end

      def log!(**payload)
        @generation.log!(**payload)
      end

      def require_deck!
        raise Error, @require_deck_message unless @deck
      end

      # Queue position for the next generated card: appended behind
      # everything (max + 1), or — inserted up_next — allocated from below
      # the deck's current minimum by more than the whole batch limit so the
      # batch lands before every existing card while keeping its own order.
      def note_position
        if @generation.inserted_up_next?
          @frontier ||= (@deck.cards.minimum(:position) || 1) - card_limit - 1
          @frontier += 1
        else
          (@deck.cards.maximum(:position) || 0) + 1
        end
      end
    end
  end
end
