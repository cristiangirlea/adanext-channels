# Changelog

All notable changes to this project are documented in this file. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Fixed

- slack: retrying a multipart delivery resumes after acknowledged parts within the same running process, preserving its original thread (#33)
- telegram: Ada's replies are delivered, the pairing code included; each inbound message now carries an ID that Telegram accepts as the reply target, where before every reply failed with `bad_request` (#24)

## [0.1.0] - 2026-12-01

### Changed

- sdk: shared channel runtime, a fake core for tests, and the manifest (#9)
- telegram: the first channel, over long polling (#10)
- discord: a channel for direct messages and one server (#11)
- echo: retry replacing the position file while another process holds it (#13)
- slack: a channel over Socket Mode (#14)
- matrix: a channel for any homeserver, over long polling (#15)

[Unreleased]: https://github.com/cristiangirlea/adanext-channels/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/cristiangirlea/adanext-channels/releases/tag/v0.1.0
