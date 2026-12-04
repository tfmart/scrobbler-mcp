# scrobbler-mcp

[![CI](https://github.com/tfmart/scrobbler-mcp/actions/workflows/ci.yml/badge.svg)](https://github.com/tfmart/scrobbler-mcp/actions/workflows/ci.yml)
[![Swift 6.0+](https://img.shields.io/badge/Swift-6.0+-orange.svg)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![MCP](https://img.shields.io/badge/MCP-Compatible-blue.svg)](https://modelcontextprotocol.io)

A [Model Context Protocol](https://modelcontextprotocol.io) server for [Last.fm](https://www.last.fm), built in Swift. Lets AI assistants search music, look up artist/album/track info, browse your listening history, and scrobble tracks to your profile.

## Installation

### Option 1: Claude Desktop — one-click (recommended)

1. Download `scrobbler-mcp.mcpb` from the [latest release](https://github.com/tfmart/scrobbler-mcp/releases/latest)
2. Double-click it (or drag it into Claude Desktop → Settings → Extensions)

That's it: no API key or config needed.

### Option 2: Any MCP client, macOS or Linux — one command

```bash
curl -fsSL https://raw.githubusercontent.com/tfmart/scrobbler-mcp/main/install.sh | bash
```

This downloads the latest binary for your platform (universal macOS, or static Linux x86_64/aarch64 that runs on any distro) to `~/.local/bin/scrobbler-mcp`, verifies its checksum, and prints the configuration for your MCP client.

## Client setup

<details>
<summary><strong>Claude Code</strong></summary>

```bash
claude mcp add lastfm -- ~/.local/bin/scrobbler-mcp
```

</details>

<details>
<summary><strong>Claude Desktop (manual JSON) / Cursor / other MCP clients</strong></summary>

Only needed if you didn't use the `.mcpb` extension. The server speaks MCP over **stdio**. Add it to `~/Library/Application Support/Claude/claude_desktop_config.json`, `.cursor/mcp.json`, or your client's equivalent:

```json
{
  "mcpServers": {
    "lastfm": {
      "command": "/Users/YOUR_USERNAME/.local/bin/scrobbler-mcp"
    }
  }
}
```

</details>

<details>
<summary><strong>Using your own Last.fm API account (optional)</strong></summary>

Release binaries include a Last.fm API key, so this is optional. To use your own instead (required when building from source), [create an API account](https://www.last.fm/api/account/create) and set both variables. The callback URL can be left blank.

```json
"env": {
  "LASTFM_API_KEY": "your_api_key",
  "LASTFM_SECRET_KEY": "your_shared_secret"
}
```

</details>

## First run

Ask your assistant to **"sign in to Last.fm"**. Your browser opens last.fm; sign in and click **Yes, allow access**. If the assistant reports the sign-in as pending, tell it you've approved and it will finish. The session is stored in the macOS Keychain, so you only do this once.

```
You: "Sign in to Last.fm"
You: "What have I been listening to this week?"
You: "Scrobble 'Bohemian Rhapsody' by Queen"
You: "Find artists similar to Radiohead"
```

## Available tools

The server exposes 20 tools:

| Category | Tools |
|----------|-------|
| **Auth** | `authenticate`, `auth_status`, `logout` |
| **Catalog** | `search`, `get_info`, `get_similar`, `get_correction`, `get_tags`, `add_tags`, `remove_tag`, `get_artist_top` |
| **User** | `get_user_info`, `get_user_recent_tracks`, `get_user_top`, `get_user_loved_tracks`, `get_user_friends`, `get_user_personal_tags` |
| **Scrobble** | `scrobble`, `update_now_playing`, `love_track` |

Catalog tools take a `type` parameter (`artist`, `album`, or `track`) instead of having one tool per entity. All read-only tools are annotated as such, so well-behaved MCP clients won't ask for confirmation on searches.

## Build from source

Prerequisites: Swift 6.0+ ([download](https://swift.org/download/)), macOS 13+ or Linux.

```bash
git clone https://github.com/tfmart/scrobbler-mcp
cd scrobbler-mcp
swift build -c release
# Source builds don't include the bundled API key, so bring your own:
export LASTFM_API_KEY="your_api_key"
export LASTFM_SECRET_KEY="your_secret"
.build/release/scrobbler-mcp
```

## Security notes

- Your Last.fm session is stored in the **macOS Keychain**. On Linux it goes in the desktop's **Secret Service** (GNOME Keyring / KWallet, via `secret-tool`) when available; on headless machines it falls back to `$XDG_CONFIG_HOME/scrobbler-mcp/session.json` (default `~/.config/scrobbler-mcp/`), readable only by your user (directory `0700`, file `0600`)
- The session can scrobble, love and tag on your behalf, but can't change your password; revoke it any time at [last.fm → Settings → Applications](https://www.last.fm/settings/applications)
- Sign-in uses Last.fm's desktop auth flow: you approve access on last.fm itself, and no local web server or open port is involved
- Session keys and auth tokens are never logged
- Release binaries are **code-signed and notarized**; the installer verifies SHA-256 checksums

## Documentation

- [API documentation](https://tfmart.github.io/scrobbler-mcp/documentation/scrobblermcp/) — generated with DocC
- [Contributing guide](CONTRIBUTING.md)
- [Model Context Protocol](https://modelcontextprotocol.io/)
- [Last.fm API](https://www.last.fm/api)

## Troubleshooting

**"Server disconnected" in your MCP client** — if you set `LASTFM_API_KEY`/`LASTFM_SECRET_KEY`, set both or neither. Source builds need both.

**Sign-in says "pending"** — approve access on the last.fm page, then ask the assistant to check the sign-in (it calls `auth_status`). The link stays valid for about an hour.

**No browser opened** (headless/SSH) — ask for the sign-in link and open it on any device.

**macOS blocks the binary** — releases are notarized, so this shouldn't happen with the installer. If you downloaded the binary manually through a browser, run `xattr -d com.apple.quarantine ~/.local/bin/scrobbler-mcp`.

**Invalid session** — say "log out of Last.fm and authenticate again".

**macOS asks for Keychain access after an update** — release builds without Developer ID signing are seen as a new app each version. Click **Always Allow**.

## License

MIT — see [LICENSE](LICENSE).

## Acknowledgments

- [Last.fm](https://www.last.fm/) for the music data API
- [ScrobbleKit](https://github.com/tfmart/ScrobbleKit) for the Swift Last.fm SDK
- [MCP Swift SDK](https://github.com/modelcontextprotocol/swift-sdk) for the protocol implementation

> Previously published as **ScrobblerContext** (`scrobblercontext-mcp` on npm, and hosted on Smithery). Both are discontinued and replaced by the prebuilt binaries and `.mcpb` extension above.
