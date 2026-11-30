module Ai
  module Agent
    module Tools
      class Finish < Base
        def self.tool_name
          "finish"
        end

        def self.schema
          {
            type: "function",
            function: {
              name: "finish",
              description: "Call when you are done: ends the generation. Prefer quality over quantity.",
              parameters: {
                type: "object",
                properties: {
                  summary: { type: "string", description: "One sentence about what you built." }
                }
              }
            }
          }
        end

        def call(args)
          context.finish!(summary: args["summary"].to_s)
          [ { done: true, notes: context.deck ? context.deck.notes.count : 0,
              cards_generated: context.cards_added }, false ]
        end
      end
    end
  end
end
