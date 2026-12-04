#!/bin/bash
# scrobbler-mcp installer
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/tfmart/scrobbler-mcp/main/install.sh | bash
#
# Downloads the latest prebuilt binary from GitHub Releases into ~/.local/bin
# and prints the MCP client configuration. Non-interactive; safe to pipe.

set -euo pipefail

REPO="tfmart/scrobbler-mcp"
INSTALL_DIR="${SCROBBLER_MCP_INSTALL_DIR:-$HOME/.local/bin}"
BINARY="scrobbler-mcp"

err() { echo "❌ $*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || err "Prebuilt binaries are currently macOS-only. On Linux, build from source: https://github.com/$REPO#build-from-source"

echo "🎵 Installing scrobbler-mcp..."

# Resolve latest release tag
TAG=$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" | grep -m1 '"tag_name"' | cut -d '"' -f 4)
[ -n "$TAG" ] || err "Could not determine the latest release. Check https://github.com/$REPO/releases"
VERSION="${TAG#v}"

TARBALL="scrobbler-mcp-${VERSION}-macos-universal.tar.gz"
URL="https://github.com/$REPO/releases/download/$TAG/$TARBALL"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "⬇️  Downloading $TAG..."
curl -fsSL "$URL" -o "$TMP/$TARBALL"

# Verify checksum against the published checksums.txt
if curl -fsSL "https://github.com/$REPO/releases/download/$TAG/checksums.txt" -o "$TMP/checksums.txt" 2>/dev/null; then
    EXPECTED=$(grep "$TARBALL" "$TMP/checksums.txt" | awk '{print $1}')
    ACTUAL=$(shasum -a 256 "$TMP/$TARBALL" | awk '{print $1}')
    [ "$EXPECTED" = "$ACTUAL" ] || err "Checksum verification failed. Aborting."
    echo "✅ Checksum verified"
fi

tar -xzf "$TMP/$TARBALL" -C "$TMP"
mkdir -p "$INSTALL_DIR"
install -m 755 "$TMP/$BINARY" "$INSTALL_DIR/$BINARY"

echo "✅ Installed $BINARY $VERSION to $INSTALL_DIR/$BINARY"
echo ""

case ":$PATH:" in
  *":$INSTALL_DIR:"*) ;;
  *) echo "💡 Note: $INSTALL_DIR is not in your PATH. The MCP configs below use the full path, so this is fine." ;;
esac

cat <<EOF

Next steps
==========

1. Add the server to your MCP client:

   Claude Code (one command):
     claude mcp add lastfm -- "$INSTALL_DIR/$BINARY"

   Claude Desktop / Cursor (claude_desktop_config.json or .cursor/mcp.json):
     {
       "mcpServers": {
         "lastfm": {
           "command": "$INSTALL_DIR/$BINARY"
         }
       }
     }

   Claude Desktop users: the .mcpb extension is even easier - download
   scrobbler-mcp.mcpb from https://github.com/$REPO/releases/latest
   and double-click it. No JSON editing needed.

2. In your AI assistant, say "sign in to Last.fm". Your browser opens
   last.fm; click "Yes, allow access". No API key needed.

EOF
