module Ai
  module Agent
    module Tools
      # Generates one image via the configured Images API and attaches it as
      # a deck media file; the model then embeds <img src="..."> in a field.
      # API/network failures are recoverable tool errors, like every tool.
      class GenerateImage < Base
        # Bounds for the optional image tool: a run may generate a few
        # low-cost images, never an unbounded gallery.
        IMAGES_PER_RUN = 4
        IMAGE_FILENAME = /\A[a-z0-9][a-z0-9_-]*\.(png|jpe?g|webp)\z/i
        # The editing prompt that turns a labeled diagram into its label-free
        # twin, so the pixel diff can localize every label.
        OCCLUSION_UNLABEL_PROMPT = "Remove ALL text labels and their thin pointer lines " \
                                   "from this diagram. Keep the drawing EXACTLY identical — " \
                                   "same position, same shapes, same colors. Erase the text " \
                                   "and pointer lines to the plain background."

        def self.tool_name
          "generate_image"
        end

        def self.schema
          {
            type: "function",
            function: {
              name: "generate_image",
              description: "Generate a picture or diagram and attach it to the deck as a " \
                           "media file. OPTIONAL and slow: call it ONLY when the user's " \
                           "request explicitly asks for an image, picture, or diagram — " \
                           "not on your own initiative. The result's `usage` shows the " \
                           "exact <img> tag to put in a field value.",
              parameters: {
                type: "object",
                properties: {
                  filename: { type: "string",
                              description: "Simple snake-case file name ending in .png/.jpg/.jpeg/.webp, e.g. 'neuron.png'." },
                  prompt: { type: "string",
                            description: "What the image should show, e.g. 'Simple labeled diagram of a neuron: soma, dendrites, axon, myelin sheath, synapse. Clean flat style, no watermark'." },
                  occlusion: { type: "boolean",
                               description: "true only when the user explicitly asked for image " \
                                            "occlusion — a labeled diagram studied by recalling " \
                                            "what each label names ('labels of parts of a " \
                                            "neuron'): auto-derives one mask per label, and " \
                                            "generates one occlusion card per mask from a single " \
                                            "occlusion note. Otherwise omit it." }
                },
                required: %w[filename prompt]
              }
            }
          }
        end

        def call(args)
          context.require_deck!
          if context.images_generated >= IMAGES_PER_RUN
            return [ { error: "the run already generated #{IMAGES_PER_RUN} images — " \
                             "that is the limit" }, true ]
          end

          filename = args.fetch("filename", "").to_s.strip
          unless filename.match?(IMAGE_FILENAME)
            return [ { error: "filename must be a simple name like 'neuron.png' (got #{filename.inspect})" }, true ]
          end
          prompt = args.fetch("prompt", "").to_s.strip
          return [ { error: "prompt is required" }, true ] if prompt.empty?
          if context.deck.media_files.exists?(filename: filename)
            return [ { error: "a media file named #{filename} already exists — pick " \
                              "another name" }, true ]
          end

          setting = Setting.current
          client = ImagesClient.new(base_url: setting.image_base_url,
                                    api_key: setting.image_api_key)
          image = client.generate(prompt: prompt,
                                  model: setting.image_model.presence || ImagesClient::DEFAULT_MODEL)

          media = context.deck.media_files.create!(
            filename: filename,
            content_type: image[:content_type].presence || MediaFile.content_type_for(filename)
          )
          begin
            attach_image_bytes(media, image[:bytes])
            if args["occlusion"]
              media.update!(masks: occlusion_masks(client, setting, image))
            end
          rescue StandardError
            media.destroy!
            raise
          end

          context.image_generated!
          context.log!(type: "status", text: "image generated", image: filename)
          result = { media: filename, images_left: IMAGES_PER_RUN - context.images_generated,
                     usage: %(<img src="#{filename}">) }
          if args["occlusion"]
            result[:masks] = media.masks.size
            result[:usage] += " — use an occlusion note type (kind 'occlusion'); one note " \
                             "referencing this image generates one card per mask"
          end
          [ result, false ]
        end

        private

        # The label-free twin is a throwaway: edit, diff, discard.
        def occlusion_masks(client, setting, image)
          clean = client.edit(prompt: OCCLUSION_UNLABEL_PROMPT,
                              image_bytes: image[:bytes],
                              model: setting.image_model.presence || ImagesClient::DEFAULT_MODEL,
                              size: image[:size])
          masks = Ai::PixelDiff.masks(labeled_bytes: image[:bytes], clean_bytes: clean[:bytes])
          context.log!(type: "status", text: "occlusion masks derived", masks: masks.size)
          masks
        end

        # MediaFile#attach_from uploads from a path; hand it a Tempfile.
        def attach_image_bytes(media, bytes)
          file = Tempfile.new([ "ai-image", ".bin" ])
          file.binmode
          file.write(bytes)
          file.flush
          media.attach_from(file.path)
        ensure
          file&.close!
        end
      end
    end
  end
end
