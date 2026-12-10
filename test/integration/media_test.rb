require "test_helper"

class MediaTest < ActionDispatch::IntegrationTest
  test "media authorizes in Rails and delegates file delivery to nginx" do
    user = User.create!(name: "range", password: "password123")
    deck = user.decks.create!(name: "Range deck")
    media = MediaFile.new(deck: deck, filename: "sound.mp3", content_type: "audio/mpeg")
    t = Tempfile.new("media")
    t.binmode
    t.write("0123456789")
    t.flush
    path = t.path
    media.attach_from(path)
    media.save!

    post login_path, params: { name: "range", password: "password123" }

    get media_deck_path(deck, "sound.mp3")
    assert_response :success
    assert_equal "audio/mpeg", response.headers["Content-Type"]
    assert_equal 'inline; filename="sound.mp3"', response.headers["Content-Disposition"]
    assert_equal "max-age=86400, public", response.headers["Cache-Control"]
    assert_equal "bytes", response.headers["Accept-Ranges"]
    assert_equal accel_path(media), response.headers["X-Accel-Redirect"]
    assert_empty response.body

    get media_deck_path(deck, "sound.mp3"), headers: { "Range" => "bytes=2-5" }
    assert_response :success
    assert_equal accel_path(media), response.headers["X-Accel-Redirect"]
    assert_empty response.body
  ensure
    File.delete(path) if path && File.exist?(path)
  end

  test "media requires login" do
    user = User.create!(name: "private", password: "password123")
    deck = user.decks.create!(name: "Private deck")

    get media_deck_path(deck, "whatever.mp3")
    assert_redirected_to login_path
  end

  private

  def accel_path(media)
    key = media.file.blob.key
    "/_active_storage/#{key[0, 2]}/#{key[2, 2]}/#{key}"
  end
end
