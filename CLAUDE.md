@AGENTS.md

Claude-specific: `/check` runs what CI runs, and the post-edit hook fails on a Go file `gofmt`
would change or cannot parse. The pre-call hook (`push-guard.sh`) refuses a push to main or a tag,
a force push, a tag, a release, an auto or admin merge, a push after a `git config` write or a
checkout of main in the same command, and a command that names a `GIT_` variable or, beside git, a
home variable other than to read it: when it does, hand over the command.
Your own notes go in `CLAUDE.local.md` (ignored).
Multi-step work: the user-level `/autonomous-delivery` skill and its `delivery-reviewer` agent
follow this file's rules.
