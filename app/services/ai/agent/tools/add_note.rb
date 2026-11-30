module Ai
  module Agent
    module Tools
      class AddNote < Base
        def self.tool_name
          "add_note"
        end

        def self.schema
          {
            type: "function",
            function: {
              name: "add_note",
              description: "Add one note (one flashcard item) to the deck, using an existing note type.",
              parameters: {
                type: "object",
                properties: {
                  note_type: { type: "string", description: "Name of an existing note type." },
                  fields: { type: "array", items: { type: "string" },
                            description: "Field values, in the note type's field order." },
                  tags: { type: "string", description: "Space-separated tags (optional)." }
                },
                required: %w[note_type fields]
              }
            }
          }
        end

        def call(args)
          context.require_deck!
          if context.limit_reached?
            return [ { notice: "card limit already reached (#{context.card_limit}) — call finish" }, true ]
          end

          type = context.deck.note_types.find_by!(name: args.fetch("note_type").to_s.strip)
          fields = Array(args.fetch("fields")).map(&:to_s)
          note = Note.create!(deck: context.deck, note_type: type, fields: fields,
                              tags: args["tags"].to_s.strip, guid: SecureRandom.uuid)
          cards = Cards::Generate.call(note, position: context.note_position)
          context.cards_added!(cards.size)
          [ { note_id: note.id, cards: cards.size, fields: note.fields,
              generated_cards: context.cards_added }, false ]
        end
      end
    end
  end
end
