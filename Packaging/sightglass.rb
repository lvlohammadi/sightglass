# Sightglass, built from source. The one source of this formula is Packaging/sightglass.rb
# in github.com/lvlohammadi/sightglass; scripts/update-tap.sh copies it unchanged to the tap
# (github.com/lvlohammadi/homebrew-tap, Formula/sightglass.rb). Change it there, not here.
class Sightglass < Formula
  desc "Menu bar system monitor that shows what is using your Mac, and why"
  homepage "https://github.com/lvlohammadi/sightglass"
  url "https://github.com/lvlohammadi/sightglass/archive/refs/tags/v0.1.0-beta.2.tar.gz"
  sha256 "e8995ad96b1fdf1c2256e471c60fe6398d8449733df6a1bb30d4d5a1588178e2"
  license "MIT"
  head "https://github.com/lvlohammadi/sightglass.git", branch: "main"

  depends_on arch: :arm64
  depends_on macos: :golden_gate # macOS 27

  uses_from_macos "swift" => :build

  # CFBundleVersion of the release: the commit count of its tag, which a source archive
  # cannot count. scripts/release.sh prints it. A --HEAD build counts its git clone.
  BUILD_NUMBER = "217".freeze

  def install
    ENV["SIGHTGLASS_BUILD_NUMBER"] = BUILD_NUMBER unless build.head?
    # Homebrew already builds in a sandbox, so SwiftPM's own is turned off; the launch
    # check needs a desktop session, which a build does not have.
    system "scripts/make-app.sh", "--disable-sandbox", "--no-launch"
    prefix.install "build/Sightglass.app"
    bin.install_symlink prefix/"Sightglass.app/Contents/Helpers/sightglass"
  end

  def caveats
    <<~EOS
      The menu bar app is in:
        #{opt_prefix}/Sightglass.app
      To find it in Launchpad and Spotlight, link it into Applications:
        ln -sf "#{opt_prefix}/Sightglass.app" /Applications/Sightglass.app
      That is a symbolic link into Homebrew's Cellar, not a copy: it follows upgrades,
      and after `brew uninstall sightglass` remove it with rm /Applications/Sightglass.app.
      Built on this Mac, it opens without the approval a downloaded copy needs.
    EOS
  end

  test do
    assert_match version.to_s, shell_output("#{bin}/sightglass --version")
    system "codesign", "--verify", "--deep", "--strict", prefix/"Sightglass.app"
    # --sample: measure here rather than read a running app's recorded history.
    assert_match '"cpu"', shell_output("#{bin}/sightglass vitals --json --sample")
  end
end
