module Ai
  module Agent
    module Tools
      class DeleteNote < Base
        def self.tool_name
          "delete_note"
        end

        def self.schema
          {
            type: "function",
            function: {
              name: "delete_note",
              description: "Delete a note (and its cards) from the deck.",
              parameters: {
                type: "object",
                properties: {
                  note_id: { type: "integer", description: "The note id from add_note/list_notes." }
                },
                required: %w[note_id]
              }
            }
          }
        end

        def call(args)
          context.require_deck!
          note = context.deck.notes.find(args.fetch("note_id"))
          note.destroy!
          [ { deleted: note.id }, false ]
        end
      end
    end
  end
end
