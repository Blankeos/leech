#!/bin/sh
# Prints the Homebrew cask for a release. Usage: scripts/cask.sh VERSION SHA256
set -eu
version=$1
sha=$2
cat <<EOF
cask "leech" do
  version "$version"
  sha256 "$sha"

  url "https://github.com/Blankeos/leech/releases/download/v#{version}/Leech-aarch64-apple-darwin.zip"
  name "Leech"
  desc "Front end for yt-dlp that downloads video and audio ready for editing"
  homepage "https://github.com/Blankeos/leech"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on formula: "ffmpeg"
  depends_on macos: :sequoia

  app "Leech.app"

  uninstall quit: "com.blankeos.leech"

  zap trash: [
    "~/Library/Application Support/Leech",
    "~/Library/Caches/Leech",
    "~/Library/Saved Application State/com.blankeos.leech.savedState",
  ]

  caveats <<~EOS
    Leech is not notarized by Apple, so macOS blocks its first launch.
    To allow it: System Settings > Privacy & Security > Open Anyway.
    macOS asks again after each update.

    On first run Leech fetches yt-dlp from its official release and checks it.
  EOS
end
EOF
