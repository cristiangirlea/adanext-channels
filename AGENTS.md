# adanext-channels, Ada's chat channels

One Go module with one plugin binary per chat app and a shared `sdk/`. Each channel speaks the
channel kind of hrn's plugin protocol v2 (cristiangirlea/harness#982) to Ada's core
(cristiangirlea/adanext-ada), which starts it, pairs senders and decides everything.

Issue #1 is the epic and lists the slices in order. Take one slice per branch.
See [Writing a channel](docs/writing-a-channel.md) for the service interface and test setup.

## Layout

| Path | Holds |
|---|---|
| `sdk/` | Shared channel runtime, splitting, formatting, retries, logging and manifest validation. |
| `sdk/fakecore/` | Pipe-based host and message store, a test proxy and dial guards for channel tests. |
| `echo/` | Directory-backed reference channel, manifest and process tests. |
| `<channel>/` | One channel each (`telegram/`, `discord/`, ...): its `main`, manifest and tests. |
| `.claude/hooks/` | gofmt, push and hidden-character checks; their tests run in CI. |
| `.github/workflows/ci.yml` | CI on GitHub's hosted Ubuntu, Windows and macOS runners (public repository). |
| `.github/workflows/release.yml`, `.github/release.sh` | A `v*` tag publishes each channel's archives (see [Releases](#releases)). |

## Build and test

Go as pinned in `go.mod`. What CI runs; run the same before a PR (`/check`):

```bash
go vet ./...
go build ./...
go test -count=1 ./...
go test -race -count=1 ./...                                  # Linux only in CI
test -z "$(gofmt -l .)"
for f in .claude/hooks/*.sh; do bash -n "$f"; done                # the hooks parse
sh .claude/hooks/go-rules.test.sh && sh .claude/hooks/push-guard.test.sh
sh .claude/hooks/hidden-chars.test.sh && sh .claude/hooks/hidden-chars.sh
bash .github/release.test.sh                                  # release dry run; Linux in CI
```

`-race` needs cgo; where it is missing run `go test -count=3 ./...` and leave `-race` to CI.
Never attach self-hosted runners: a public repository's pull requests must never reach a
maintainer's machines.

## Releases

The repository is one Go module, so a release is a root `vX.Y.Z` tag; per-channel tags would
not be module versions. A maintainer tags `main`; `release.yml` then tests the module and
publishes `ada-channel-<name>_<version>_<os>_<arch>` archives (`.tar.gz`, `.zip` on Windows)
holding the binary, its `channel.json` and the licence, plus `SHA256SUMS`. Every top-level
directory with a `channel.json` and a `main.go` is released, except `echo`.

## Rules of this repository

- **A channel decides nothing.** It reports who wrote what and delivers what it is told. Pairing,
  allowlists, approvals and permissions belong to Ada's core; a channel never answers a sender on
  its own.
- **Only its own secret and its own hosts.** A channel reads one token from its environment, never
  logs it, and contacts only the hosts its manifest lists.
- **Free services without payment details.** A channel that needs a paid plan or a payment card is
  not built without a maintainer's decision (issue #7).
- **Dependencies per channel.** A channel may use its service's maintained client library;
  `sdk/` uses only the standard library and harness's contracts module. Each new dependency is named and argued in its PR.
- **Tests never call a real service.** Fake service APIs and the fake core only; no tokens in
  tests or fixtures. A manual check with a test bot is recorded in the PR, never automated.
- Every PR updates `docs/` for a behaviour it adds or changes, and ticks its slice in the epic.

## Working rules

- **A branch delivers what it is for, nothing else.** One purpose per branch (one issue; short
  name, as in `telegram`) and one PR that closes it, listing the files it touches and why. A
  branch finishes everything its issue asks.
- **Review findings:** every defect, security point or missing test in what the branch touches is
  fixed in the branch before the push. Nits are dropped. Only work outside the branch, or a
  decision a maintainer must make, becomes an issue.
- **Everything is tested before a merge**: the full local checks (`/check`), tests for every
  behaviour the change adds or alters, CI green, an independent review with its findings fixed,
  and a security read of the diff with nothing open, all on the head being merged. Merge the
  default branch in once before those final checks, or for a conflict. What could not be tested
  is said in the PR and waits for a maintainer. Merge only through the PR
  (`gh pr merge <n> --merge --delete-branch --match-head-commit <sha>`). Never `--auto` or
  `--admin`, never push to `main`, never tag or release: hand over the command. Rulesets protect
  `main` and release tags (`v*` and `<channel>/v*`).
- Commit messages: the area first, lower case, then a plain sentence (`telegram: retry a delivery
  after a rate limit`). Findings and reasons go into the PR review, not one commit per finding. No
  emoji, no AI attribution anywhere.
- Tests first, seen failing. Files are LF (`.gitattributes`). Secrets are never read, printed or
  committed. Small diffs: don't restyle what you didn't change. Not sure? Ask, with one proposal.
- **Changelog and releases.** `CHANGELOG.md` follows Keep a Changelog. A change users get has its
  line under `## [Unreleased]`, added in one Markdown-only changelog PR after the code PRs merge
  (one per batch; CI-, test- and internal-docs-only changes skip it). A release, only when a
  maintainer asks, is a prep PR that moves those lines under `## [X.Y.Z] - YYYY-MM-DD`, leaves
  Unreleased empty, updates the compare links and every place naming the version, and says "Part
  of #N", never a closing keyword; after it merges with CI green, a maintainer tags `vX.Y.Z` on that
  merge commit and the GitHub release notes are that section.
