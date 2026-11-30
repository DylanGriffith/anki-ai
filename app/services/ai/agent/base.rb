module Ai
  module Agent
    # Shared agent loop for the two generation modes: DeckBuilder ("New AI
    # Deck", adds the create_deck tool) and CardAdder ("Add AI cards to an
    # existing deck"). The model gets a small set of ActiveRecord-backed
    # operations (Ai::Agent::Tools::*), each scoped to the deck under
    # construction; every step is journaled to the generation's transcript so
    # the status page can poll.
    #
    # The loop is deliberately simple and bounded:
    #   system+user prompt -> model response -> run tool calls ->
    #   append results -> repeat, until `finish`, the card limit, or the
    #   turn budget.
    # Tool errors are returned as results (error: true) so the model can
    # recover; only infrastructure errors (API down, invalid JSON) fail the
    # generation.
    #
    # This class owns the loop, the prompts and the transcript; the mutable
    # run state (deck, counters, finish flag) lives in Context, and each
    # tool is a small object over that context.
    class Base
      MAX_TURNS = 24

      # Card-writing rules shared by both modes; mode prompts are composed
      # from these blocks.
      CARD_RULES = <<~RULES
        Card-writing rules (they matter):
        - Atomic: one fact, name, or question per card.
        - The front asks a specific question the back answers directly.
        - Cloze notes use {{c1::…}} deletions in the Text field (kind: 'cloze').
        - No markdown in field values; plain text and simple HTML only.
        - An <img> belongs in exactly ONE field of a note. The back template
          already re-renders the front side, so repeating the same <img> in
          the answer field shows the picture twice at full height.
      RULES

      DB_WARNING = <<~WARNING
        You are writing cards to a real database — your tool calls have
        side effects. Recover from tool errors by calling the tool again with
        corrected arguments.
      WARNING

      def initialize(generation, client: nil)
        @generation = generation
        @client = client || default_client
        @context = Context.new(generation, require_deck_message: require_deck_message)
        @context.deck = initial_deck
        @messages = [
          { role: "system", content: system_prompt },
          { role: "user", content: generation.prompt }
        ]
      end

      def call
        @generation.log!(type: "status", text: "starting", model: @generation.model)
        MAX_TURNS.times do |turn|
          @generation.update!(turn_count: turn + 1)
          reply = @client.chat(model: @generation.model, messages: @messages, tools: tools,
                               on_delta: ->(state) {
                                 @generation.log_stream!(text: state[:content],
                                                         thinking: state[:thinking],
                                                         tool_calls: state[:tool_calls],
                                                         chars: state[:content].length +
                                                                state[:thinking].length)
                               })

          @messages << { role: "assistant", content: history_content(reply[:content]),
                         tool_calls: reply[:tool_calls].map { |c| { id: c[:id], type: "function",
                                                                   function: { name: c[:name],
                                                                               arguments: JSON.generate(c[:arguments]) } } } }
          log_assistant(reply)

          if reply[:tool_calls].empty?
            # The model replied without acting — nudge it back to tools; the
            # next iteration's budget check ends the loop if it keeps this up.
            @messages << { role: "user",
                           content: "Continue with your tool calls, or call finish when you are done." }
            next
          end

          reply[:tool_calls].each do |call|
            result, error = run_tool(call[:name], call[:arguments])
            @messages << { role: "tool", tool_call_id: call[:id], content: JSON.generate(result) }
            @generation.log!(type: "tool", name: call[:name], arguments: call[:arguments],
                             result: result, error: error, at: Time.now.utc.to_i)
            break if @context.finished?
          end

          if @context.finished?
            break
          elsif @context.limit_reached?
            # Deterministic stop: the run ends the moment card_limit cards
            # exist, whatever the model wanted to do next.
            @generation.log!(type: "status", text: "card limit reached",
                             cards: @context.cards_added, limit: @context.card_limit)
            @context.finish!(summary: "stopped at the card limit (#{@context.card_limit} cards)")
            break
          end
        end

        unless @context.finished?
          raise Error, "the model did not call finish within #{MAX_TURNS} turns"
        end
      rescue Error => e
        @generation.clear_stream!
        @generation.update!(status: :failed, error: e.message, finished_at: Time.now.utc)
        @generation.log!(type: "status", text: "failed", error: e.message)
        :failed
      else
        :done
      end

      private

      # The two modes differ in these hooks, and only these.
      def initial_deck
        nil # DeckBuilder has none until create_deck runs
      end

      def offered_tools
        tools = %w[upsert_note_type add_note update_note delete_note list_notes search_notes finish]
        tools << "generate_image" if images_configured?
        tools
      end

      def role_prompt
        "You are a flashcard card writer for a spaced-repetition study app (Anki-style)."
      end

      def workflow_prompt
        "" # subclasses replace
      end

      def tools
        Tools::ORDER.filter_map do |name|
          Tools.registry[name].schema if offered_tools.include?(name)
        end
      end

      def system_prompt
        [ role_prompt, workflow_prompt, CARD_RULES, limit_prompt, existing_deck_prompt,
          images_prompt, DB_WARNING ].reject(&:blank?).join("\n\n")
      end

      # Mode hook: nothing to show in Base; CardAdder seeds a sample of the
      # deck's existing cards so the model is grounded even without calling
      # list_notes first.
      def existing_deck_prompt
        ""
      end

      # Prompt guidance for the optional image tool; only when the image API
      # is configured (rake ai:image_config[...]).
      def images_prompt
        return "" unless images_configured?

        "The generate_image tool creates a picture or diagram and attaches it to the " \
          "deck as a media file (at most #{Tools::GenerateImage::IMAGES_PER_RUN} per run). It is OPTIONAL and " \
          "slower than everything else: call it ONLY when the user's request explicitly " \
          "asks for a picture, diagram, image, or visual — never on your own " \
          "initiative, and never for decks that are fine as plain text cards. When you " \
          "do use it, reference the generated file in field values as " \
          "<img src='filename.png'> (never remote or data URLs), and write cards around " \
          "what the image shows.\n" \
          "Occlusion: when the user explicitly asks for image occlusion (a labeled " \
          "diagram studied by recalling what each label names, e.g. 'labels of parts " \
          "of a neuron'), pass occlusion: true to " \
          "generate_image, then create one occlusion note type (kind 'occlusion', fields " \
          "['Image', 'Notes'], front template '{{Image}}', back template " \
          "'{{Image}}<hr>{{Notes}}') and exactly ONE occlusion note whose Image field " \
          "holds the <img>. The app derives one mask per label and generates one card " \
          "per mask — the front covers one label, the answer reveals it. Do not add " \
          "several notes for the same occlusion image."
      end

      def images_configured?
        Setting.current.image_configured?
      end

      def limit_prompt
        "Target about #{@context.card_limit} cards (fewer is fine when quality demands it, " \
          "more is not — the run stops automatically at #{@context.card_limit} cards)."
      end

      def default_client
        setting = Setting.current
        Client.new(base_url: setting.base_url, api_key: setting.api_key)
      end

      def require_deck_message
        "there is no deck to work with yet"
      end

      # The model's own words go back into the chat history; cap pathological
      # monologues so a looping model cannot bloat (and slow) every later
      # request. Thinking is never sent back — providers ignore or reject it.
      HISTORY_TEXT_MAX = 8_000

      def history_content(text)
        return text if text.nil? || text.length <= HISTORY_TEXT_MAX

        "#{text.first(4_000)}\n…[truncated #{text.length - 6_000} characters]…\n#{text.last(2_000)}"
      end

      def log_assistant(reply)
        entry = { type: "assistant", turn: @generation.turn_count, at: Time.now.utc.to_i }
        entry[:text] = reply[:content] if reply[:content].present?
        entry[:thinking] = reply[:thinking] if reply[:thinking].present?
        entry[:tool_calls] = reply[:tool_calls].map { |c| c[:name] } if reply[:tool_calls].any?
        @generation.log_assistant!(entry)
      end

      # Executes one tool; returns [result_hash, error_flag]. Tool errors are
      # results the model can see and recover from, not exceptions.
      def run_tool(name, args)
        tool_class = Tools.registry[name]
        return [ { error: "unknown tool #{name.inspect}" }, true ] unless tool_class

        tool_class.new(@context).call(args)
      rescue ActiveRecord::RecordInvalid => e
        [ { error: e.record.errors.full_messages.to_sentence }, true ]
      rescue StandardError => e
        [ { error: "#{e.class}: #{e.message}" }, true ]
      end
    end
  end
end
