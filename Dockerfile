# Build stage
FROM swift:6.0 AS builder

WORKDIR /app

COPY Package.swift Package.resolved ./
RUN swift package resolve

COPY Sources ./Sources
COPY Tests ./Tests
RUN swift build -c release

# Runtime stage - must match the builder's Swift runtime libraries
FROM swift:6.0-slim

WORKDIR /app

COPY --from=builder /app/.build/release/scrobbler-mcp .

# Source builds have no bundled Last.fm app credentials, so pass your own at runtime:
#   docker run -e LASTFM_API_KEY=... -e LASTFM_SECRET_KEY=... -i scrobbler-mcp
# Sign-in can't open a browser from a container: call authenticate with auto_open=false
# and open the returned auth_url yourself, then call auth_status.
ENTRYPOINT ["./scrobbler-mcp"]
