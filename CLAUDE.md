# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Commands

### Building and Running
- Build: `swift build`
- Run: `swift run scrobbler-mcp`
- Test: `swift test`
- Clean: `swift package clean`
- Docs: `swift package generate-documentation --target ScrobblerMCP`

### Environment Setup
Release binaries embed the Last.fm app credentials (CI runs `scripts/embed-credentials.sh` from the
`LASTFM_APP_API_KEY`/`LASTFM_APP_SHARED_SECRET` secrets into `Server/BundledCredentials.swift`, which is
committed empty — never commit it filled; CI checks). Source builds need your own:
```bash
export LASTFM_API_KEY="your_api_key_here"
export LASTFM_SECRET_KEY="your_secret_key_here"
```
Set both or neither; env vars override the bundled credentials.

### Distribution
Releases are produced by `.github/workflows/release.yml` on version tags (`git tag v2.0.0 && git push origin v2.0.0`):
signed/notarized universal macOS binary (tar.gz), static musl Linux binaries for x86_64/aarch64 (Static Linux SDK, signature-verified), a `.mcpb` Claude Desktop extension built from `mcpb/manifest.json`,
and `server.json` (MCP Registry metadata, SHA-256 filled in by CI). The `install.sh` at the repo root is the
user-facing one-line installer that downloads the latest release binary. There is no npm distribution.

## Architecture Overview

This is a **Model Context Protocol (MCP) server** that provides Last.fm API access to AI assistants. The architecture follows a clean separation between protocol handling, service layer, and domain models.

### Core Components

**MCPServer** (`Sources/ScrobblerMCP/Server/MCPServer.swift`)
- Main MCP protocol server using Swift MCP SDK
- Handles stdio transport and tool registration
- Entry point is `ScrobblerMCPMain.swift`

**LastFMService** (`Sources/ScrobblerMCP/Services/LastFMService.swift`)
- Core service wrapping ScrobbleKit for Last.fm API calls
- Implements the Last.fm desktop auth flow (`requestAuthToken`, `completeDesktopAuth`) with session persistence
- Handles all API operations: search, scrobble, user data, etc.

**Tool System Architecture**
- **ToolRegistry** (`Sources/ScrobblerMCP/Tools/ToolRegistry.swift`): Central registry managing all tool categories
- **ToolExecutor** (`Sources/ScrobblerMCP/Tools/ToolExecutor.swift`): Executes tools and validates arguments
- **Tool Categories** (`Sources/ScrobblerMCP/Tools/Categories/`): Organized by domain

### Authentication Flow
Last.fm desktop auth flow ("Sign in with Last.fm"), no local HTTP server:
1. `authenticate` calls `auth.getToken`, opens `last.fm/api/auth?api_key=…&token=…`, polls `auth.getSession` for up to `wait_seconds` (default 45, since clients time out long tool calls)
2. If not yet approved it returns `authorization_pending`; the token lives in `PendingAuthStore` and `auth_status` completes the exchange
3. Session key persisted (macOS Keychain) and restored on startup
4. All authenticated operations validate session before execution

Security invariants (do not regress):
- Auth tokens, API signatures and session keys are never logged
- All logging goes to stderr; stdout carries only MCP JSON-RPC messages (child processes such as the browser opener get /dev/null)
- Tool failures return `isError: true`

### Dependencies
- **ScrobbleKit**: Last.fm API Swift SDK
- **MCP Swift SDK**: Model Context Protocol implementation

### Session Management
- `SessionManager`: Thread-safe session state management
- `SessionPersistenceManager`: Saves/restores sessions across restarts and caches the loaded session per process. Stores (`SessionStore`): one Keychain item on macOS; on Linux the Secret Service via `secret-tool`, falling back to an owner-only `$XDG_CONFIG_HOME/scrobbler-mcp/session.json`. Legacy layouts (two Keychain items / base64 files in `~/.config/lastfm-mcp-server`) are migrated on first load

### Tool Organization
The server exposes ~20 consolidated tools across auth, catalog (search/info/tags/similar), user data, and scrobbling.
Tools use type/kind enum parameters instead of per-entity variants (e.g. one `search` tool with `type: artist|album|track`).
Every tool carries MCP annotations (`readOnlyHint`, `destructiveHint`, `idempotentHint`).

### Response Formatting
All tool responses use structured data via `ResponseFormatters.swift` to ensure consistent JSON output for MCP clients.
