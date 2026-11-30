module Ai
  module Agent
    # One tool = one object: a name, an OpenAI function schema, and
    # #call(args) -> [result_hash, error_flag]. Tool errors are returned as
    # results (error: true) so the model can see and correct them; only
    # infrastructure errors (API down, invalid JSON) fail the generation —
    # that containment lives in the agent loop's run_tool.
    module Tools
      # Stable prompt order for the offered tools.
      ORDER = %w[create_deck upsert_note_type generate_image add_note update_note
                  delete_note list_notes search_notes finish].freeze

      # name -> tool class. A method, not a constant: sibling classes may
      # not be loaded yet when this file is required.
      def self.registry
        {
          "create_deck" => CreateDeck,
          "upsert_note_type" => UpsertNoteType,
          "generate_image" => GenerateImage,
          "add_note" => AddNote,
          "update_note" => UpdateNote,
          "delete_note" => DeleteNote,
          "list_notes" => ListNotes,
          "search_notes" => SearchNotes,
          "finish" => Finish
        }
      end

      class Base
        attr_reader :context

        def initialize(context)
          @context = context
        end

        def self.tool_name
          raise NotImplementedError
        end

        def self.schema
          raise NotImplementedError
        end

        private

        # Compact note summaries shared by the listing/search tools.
        def note_payload(note)
          { note_id: note.id, note_type: note.note_type.name,
            fields: note.fields, tags: note.tags_list }
        end

        def notes_payload(scope)
          scope.map { |note| note_payload(note) }
        end
      end
    end
  end
end
