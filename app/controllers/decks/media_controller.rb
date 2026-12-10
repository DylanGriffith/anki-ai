class Decks::MediaController < ApplicationController
  before_action :require_login

  # Authorize in Rails, then let nginx serve the file and handle Range requests.
  def show
    deck = Deck.visible_to(current_user).find(params[:id])
    media = deck.media_files.find_by!(filename: params[:filename])
    key = media.file.blob.key

    response.headers["Cache-Control"] = "public, max-age=86400"
    response.headers["Accept-Ranges"] = "bytes"
    response.headers["X-Accel-Redirect"] =
      "/_active_storage/#{key[0, 2]}/#{key[2, 2]}/#{key}"
    set_media_headers(media)
    head :ok
  end

  private

  # Download name for Content-Disposition: a bare base name (no path
  # separators) with the characters that could break out of the
  # quoted-string (quotes, backslashes, CR/LF) removed.
  def safe_filename(media)
    File.basename(media.filename.to_s).gsub(/["\\\r\n]/, "")
  end

  def set_media_headers(media)
    response.headers["Content-Type"] = media.content_type
    response.headers["Content-Disposition"] =
      %(inline; filename=\"#{safe_filename(media)}\")
  end
end
