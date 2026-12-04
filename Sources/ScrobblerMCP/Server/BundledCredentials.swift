//
//  BundledCredentials.swift
//  scrobbler-mcp
//
//  The Last.fm application credentials shipped inside release binaries, so users can
//  just "Sign in with Last.fm" without registering their own API account.
//
//  DO NOT commit real values here. This file is checked in empty; the release workflow
//  overwrites it with `scripts/embed-credentials.sh` using the LASTFM_APP_API_KEY and
//  LASTFM_APP_SHARED_SECRET repository secrets before building.
//
//  Values are XOR-masked only so they don't show up in `strings`. That is obfuscation,
//  not secrecy: like every desktop Last.fm client, a determined user can extract them.
//

enum BundledCredentials {
    static let mask: [UInt8] = []
    static let apiKey: [UInt8] = []
    static let sharedSecret: [UInt8] = []
}
