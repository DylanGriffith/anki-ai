module Ai
  module Agent
    module Tools
      class SearchNotes < Base
        LIMIT = 25

        def self.tool_name
          "search_notes"
        end

        def self.schema
          {
            type: "function",
            function: {
              name: "search_notes",
              description: "Search the deck's notes for a text snippet (case-insensitive, " \
                           "fields and tags) — e.g. to check whether a card already exists " \
                           "before adding it. Returns up to 25 matches.",
              parameters: {
                type: "object",
                properties: {
                  query: { type: "string", description: "Text to search for, e.g. 'mitose' or 'Biology::Cell'." }
                },
                required: %w[query]
              }
            }
          }
        end

        def call(args)
          context.require_deck!
          query = args.fetch("query", "").to_s.strip
          return [ { error: "query is required" }, true ] if query.empty?

          pattern = "%#{query.gsub(/[\\%_]/) { |ch| "\\#{ch}" }}%"
          scope = context.deck.notes
                          .where("fields LIKE :p ESCAPE '\\' OR tags LIKE :p ESCAPE '\\'", p: pattern)
                          .order(:id)
          total = scope.count
          result = { query: query, notes: notes_payload(scope.limit(LIMIT)),
                     matches: total }
          if total > LIMIT
            result[:notice] = "showing the first #{LIMIT} of #{total} matches — " \
                              "make the query more specific"
          end
          [ result, false ]
        end
      end
    end
  end
end
