module Ai
  module Agent
    module Tools
      class UpsertNoteType < Base
        def self.tool_name
          "upsert_note_type"
        end

        def self.schema
          {
            type: "function",
            function: {
              name: "upsert_note_type",
              description: "Create (or update) a note type the deck's notes will use. " \
                           "Default to one shared type like Basic (Front/Back).",
              parameters: {
                type: "object",
                properties: {
                  name: { type: "string", description: "Note type name, e.g. 'Basic'." },
                  kind: { type: "string", enum: %w[standard cloze],
                          description: "'cloze' for {{c1::…}} deletion notes; otherwise 'standard'." },
                  fields: { type: "array", items: { type: "string" },
                            description: "Field names in order, e.g. ['Front', 'Back']." },
                  front_template: { type: "string",
                                    description: "Front (question) template, e.g. '{{Front}}'." },
                  back_template: { type: "string",
                                   description: "Back (answer) template, e.g. '{{FrontSide}}<hr>{{Back}}'." },
                  css: { type: "string", description: "Optional card CSS." }
                },
                required: %w[name fields front_template back_template]
              }
            }
          }
        end

        def call(args)
          context.require_deck!
          name = args.fetch("name").to_s.strip
          kind = %w[cloze occlusion].include?(args["kind"]) ? args["kind"].to_sym : :standard
          fields = Array(args.fetch("fields")).map(&:to_s)
          front = args.fetch("front_template").to_s
          back = args.fetch("back_template").to_s

          type = context.deck.note_types.find_or_initialize_by(name: name)
          type.kind = kind
          type.field_names = fields
          type.templates = [ { "name" => name, "front" => front, "back" => back } ]
          type.card_requirements = requirements_for(front, fields, kind)
          type.css = args["css"].to_s
          type.save!
          [ { note_type: type.name, fields: type.field_names }, false ]
        end

        private

        # Which fields make a card generatable: fields the front template
        # actually shows (same shape Anki stores for 'req', but with names).
        def requirements_for(front, fields, kind)
          return [ [ 0, "any", fields ] ] if kind == :cloze || kind == :occlusion

          shown = fields.select { |f| front.to_s.match?(/\{\{#{Regexp.escape(f)}\}\}/) }
          shown = [] if fields.empty?
          [ [ 0, "any", shown ] ]
        end
      end
    end
  end
end
