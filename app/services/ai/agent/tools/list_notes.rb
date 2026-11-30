module Ai
  module Agent
    module Tools
      class ListNotes < Base
        # Caps that keep tool results (and the model's context) bounded even
        # on decks with tens of thousands of cards.
        LIMIT = 50

        def self.tool_name
          "list_notes"
        end

        def self.schema
          {
            type: "function",
            function: {
              name: "list_notes",
              description: "List the deck's first notes (up to 50: id, note type, fields, tags) " \
                           "to review what you built. Use search_notes to find specific " \
                           "content beyond the first 50.",
              parameters: { type: "object", properties: {} }
            }
          }
        end

        def call(_args)
          context.require_deck!
          total = context.deck.notes.count
          result = { notes: notes_payload(context.deck.notes.order(:id).limit(LIMIT)),
                     total_notes: total }
          if total > LIMIT
            result[:notice] = "showing the first #{LIMIT} of #{total} notes — " \
                              "use search_notes to find specific content"
          end
          [ result, false ]
        end
      end
    end
  end
end
