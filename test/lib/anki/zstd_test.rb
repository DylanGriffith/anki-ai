require "test_helper"

class Anki::ZstdTest < ActiveSupport::TestCase
  test "detects the zstd frame magic" do
    assert Anki::Zstd.zstd?(Anki::Zstd.compress("hello"))
    assert_not Anki::Zstd.zstd?("PK\x03\x04")
    assert_not Anki::Zstd.zstd?("")
  end

  test "round-trips through whichever backend is available" do
    assert_equal "hello zstd", Anki::Zstd.decompress(Anki::Zstd.compress("hello zstd"))
  end

  # The regression these cover: a bare "zstd" that is not on PATH used to raise
  # Errno::ENOENT and abort the whole candidate loop, so the absolute paths
  # (/bin/zstd, /usr/bin/zstd, ...) were never probed.
  test "decompresses through the CLI with an empty PATH" do
    skip "no zstd binary at an absolute path" unless absolute_zstd?

    payload = Anki::Zstd.compress("hello zstd")
    with_empty_path do
      without_libzstd do
        assert_equal "hello zstd", Anki::Zstd.decompress(payload)
      end
    end
  end

  test "compresses through the CLI with an empty PATH" do
    skip "no zstd binary at an absolute path" unless absolute_zstd?

    compressed = with_empty_path { without_libzstd { Anki::Zstd.compress("hello zstd") } }

    assert Anki::Zstd.zstd?(compressed)
    assert_equal "hello zstd", Anki::Zstd.decompress(compressed)
  end

  private

  def absolute_zstd?
    Anki::Zstd::COMPRESS_BINARIES.any? { |cmd| cmd.start_with?("/") && File.executable?(cmd) }
  end

  def with_empty_path
    original = ENV["PATH"]
    ENV["PATH"] = ""
    yield
  ensure
    ENV["PATH"] = original
  end

  # Hides libzstd so decompress/compress have to fall back to the CLI.
  def without_libzstd
    Anki::Zstd.singleton_class.alias_method(:real_libzstd_functions, :libzstd_functions)
    Anki::Zstd.singleton_class.define_method(:libzstd_functions) { nil }
    yield
  ensure
    Anki::Zstd.singleton_class.alias_method(:libzstd_functions, :real_libzstd_functions)
    Anki::Zstd.singleton_class.remove_method(:real_libzstd_functions)
  end
end
