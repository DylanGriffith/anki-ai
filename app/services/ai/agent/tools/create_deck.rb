module Ai
  module Agent
    module Tools
      class CreateDeck < Base
        def self.tool_name
          "create_deck"
        end

        def self.schema
          {
            type: "function",
            function: {
              name: "create_deck",
              description: "Create the flashcard deck. Call this exactly once, before adding note types or notes.",
              parameters: {
                type: "object",
                properties: {
                  name: { type: "string", description: "Deck name, e.g. 'French A1 Verbs'." },
                  description: { type: "string", description: "Short deck description (optional)." }
                },
                required: %w[name]
              }
            }
          }
        end

        def call(args)
          return [ { error: "deck already created for this generation" }, true ] if context.deck

          deck = Deck.create!(user: context.user, name: args.fetch("name").to_s.strip,
                              description: args["description"].to_s.strip)
          context.deck = deck
          context.generation.update!(deck: deck)
          context.log!(type: "status", text: "deck created", deck: deck.name)
          [ { deck_id: deck.id, name: deck.name }, false ]
        end
      end
    end
  end
end
