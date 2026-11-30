module Ai
  module Agent
    module Tools
      class UpdateNote < Base
        def self.tool_name
          "update_note"
        end

        def self.schema
          {
            type: "function",
            function: {
              name: "update_note",
              description: "Update an existing note's field values or tags.",
              parameters: {
                type: "object",
                properties: {
                  note_id: { type: "integer", description: "The note id from add_note/list_notes." },
                  fields: { type: "array", items: { type: "string" },
                            description: "New field values (all fields, in order)." },
                  tags: { type: "string" }
                },
                required: %w[note_id]
              }
            }
          }
        end

        def call(args)
          context.require_deck!
          note = context.deck.notes.find(args.fetch("note_id"))
          note.fields = args["fields"].map(&:to_s) if args.key?("fields")
          note.tags = args["tags"].to_s.strip if args.key?("tags")
          note.save!
          [ { note_id: note.id, updated: true }, false ]
        end
      end
    end
  end
end
