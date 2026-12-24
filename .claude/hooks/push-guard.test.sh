#!/bin/sh
# Checks push-guard.sh on the spellings it must refuse (exit 2, one line on stderr) and the ones it
# must let through (exit 0). Each case is the hook's JSON input; commands are written JSON-escaped.
set -u
hook="$(cd "$(dirname "$0")" && pwd)/push-guard.sh"
fail() { printf 'push-guard.test: %s\n' "$1" >&2; exit 1; }
tmp=$(mktemp -d) || fail "mktemp failed"
trap 'rm -rf "$tmp"' EXIT

# The owner's own git configuration must not change the outcome.
GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL="$tmp/gitconfig"
export GIT_CONFIG_NOSYSTEM GIT_CONFIG_GLOBAL
: > "$tmp/gitconfig"
g() { git -c user.name=t -c user.email=t@example.com "$@"; }

# onmain: on main. onfeat: on my-branch, with a local tag v1.0 and a known remote branch
# old-feature. upmain: on feat, whose push destination is origin/main (push.default=upstream).
for r in onmain onfeat upmain; do
  mkdir "$tmp/$r" && g -C "$tmp/$r" init -q && g -C "$tmp/$r" checkout -q -b main &&
    g -C "$tmp/$r" commit -q --allow-empty -m init &&
    g -C "$tmp/$r" remote add origin https://example.invalid/r.git || fail "setting up $r failed"
done
g -C "$tmp/onfeat" checkout -q -b my-branch && g -C "$tmp/onfeat" tag v1.0 &&
  g -C "$tmp/onfeat" update-ref refs/remotes/origin/old-feature HEAD &&
  g -C "$tmp/onfeat" config alias.st status &&
  g -C "$tmp/onfeat" config alias.ship "push origin main" &&
  g -C "$tmp/onfeat" config alias.yolo "!git push --force origin my-branch" &&
  g -C "$tmp/onfeat" config alias.split '!git pu\
sh origin main' &&
  g -C "$tmp/onfeat" config alias.envship '!GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=x GIT_CONFIG_VALUE_0=y git status' &&
  g -C "$tmp/onfeat" config alias.h '!HOME=/tmp/h exec' ||
  fail "setting up onfeat failed"
g -C "$tmp/upmain" checkout -q -b feat && g -C "$tmp/upmain" update-ref refs/remotes/origin/main HEAD &&
  g -C "$tmp/upmain" config branch.feat.remote origin &&
  g -C "$tmp/upmain" config branch.feat.merge refs/heads/main &&
  g -C "$tmp/upmain" config push.default upstream || fail "setting up upmain failed"
onmain=$tmp/onmain onfeat=$tmp/onfeat upmain=$tmp/upmain
# onfeat also knows old-feature on a remote named up/stream, and has aliases deep1 to deep7, each
# naming the next. detached: on no branch.
g -C "$onfeat" update-ref refs/remotes/up/stream/old-feature HEAD || fail "setting up up/stream failed"
for i in 1 2 3 4 5 6; do
  g -C "$onfeat" config "alias.deep$i" "deep$((i + 1))" || fail "setting up the aliases failed"
done
g -C "$onfeat" config alias.deep7 status || fail "setting up the aliases failed"
detached=$tmp/detached
g clone -q "$onmain" "$detached" && g -C "$detached" checkout -q --detach || fail "setting up detached failed"
# spaced: on feat, in a directory whose name has a space.
spaced="$tmp/with space"
mkdir "$spaced" && g -C "$spaced" init -q && g -C "$spaced" checkout -q -b feat &&
  g -C "$spaced" commit -q --allow-empty -m init || fail "setting up spaced failed"
# tabbed: on main, in a directory whose name has a tab. twin: on feat, the same name with a space.
# Windows file names cannot hold a tab, so the cases that need them are skipped there.
tabbed="$tmp/x	y" twin="$tmp/x y" tabjson="$tmp/x\\ty"
if ! { mkdir "$tabbed" && g -C "$tabbed" init -q; } 2>/dev/null; then
  case $(uname -s) in
    MINGW* | MSYS* | CYGWIN*) tabbed= ;;
    *) fail "setting up tabbed failed" ;;
  esac
else
  g -C "$tabbed" checkout -q -b main &&
    g -C "$tabbed" commit -q --allow-empty -m init &&
    g -C "$tabbed" remote add origin https://example.invalid/r.git || fail "setting up tabbed failed"
  mkdir "$twin" && g -C "$twin" init -q && g -C "$twin" checkout -q -b feat &&
    g -C "$twin" commit -q --allow-empty -m init || fail "setting up twin failed"
fi

# follow: on feat, with push.followTags on.
follow=$tmp/follow
mkdir "$follow" && g -C "$follow" init -q && g -C "$follow" checkout -q -b feat &&
  g -C "$follow" commit -q --allow-empty -m init &&
  g -C "$follow" remote add origin https://example.invalid/r.git &&
  g -C "$follow" config push.followTags true || fail "setting up follow failed"
# mapped: on feat, where remote.origin.push sends feat to main.
mapped=$tmp/mapped
mkdir "$mapped" && g -C "$mapped" init -q && g -C "$mapped" checkout -q -b feat &&
  g -C "$mapped" commit -q --allow-empty -m init &&
  g -C "$mapped" remote add origin https://example.invalid/r.git &&
  g -C "$mapped" config remote.origin.push refs/heads/feat:refs/heads/main || fail "setting up mapped failed"
# bare, two, odd: on feat; origin's mirror key has no value, is 2, or is not a boolean.
for r in bare two odd; do
  mkdir "$tmp/$r" && g -C "$tmp/$r" init -q && g -C "$tmp/$r" checkout -q -b feat &&
    g -C "$tmp/$r" commit -q --allow-empty -m init &&
    g -C "$tmp/$r" remote add origin https://example.invalid/r.git || fail "setting up $r failed"
done
printf '[remote "origin"]
	mirror
' >> "$tmp/bare/.git/config" &&
  g -C "$tmp/two" config remote.origin.mirror 2 &&
  g -C "$tmp/odd" config remote.origin.mirror maybe || fail "setting up the mirror keys failed"
# legacy, oldbranch: on feat; a remotes/ file maps feat to main, or a branches/ file names main.
# tracking: upmain with push.default=tracking. falsekeys: mirror and push.followTags set false.
# badbool: push.followTags is not a boolean. dotdot, dotone: a remotes/ file named ..x or .x.
# broken: a configuration git cannot parse, so the repository cannot be read.
for r in legacy oldbranch falsekeys badbool dotdot dotone broken; do
  mkdir "$tmp/$r" && g -C "$tmp/$r" init -q && g -C "$tmp/$r" checkout -q -b feat &&
    g -C "$tmp/$r" commit -q --allow-empty -m init || fail "setting up $r failed"
done
mkdir -p "$tmp/legacy/.git/remotes" "$tmp/oldbranch/.git/branches" &&
  printf 'URL: https://example.invalid/r.git
Push: refs/heads/feat:refs/heads/main
' > "$tmp/legacy/.git/remotes/up" &&
  printf 'https://example.invalid/r.git#main
' > "$tmp/oldbranch/.git/branches/up" &&
  g -C "$tmp/falsekeys" remote add origin https://example.invalid/r.git &&
  g -C "$tmp/falsekeys" config remote.origin.mirror false &&
  g -C "$tmp/falsekeys" config push.followTags false &&
  g -C "$tmp/badbool" remote add origin https://example.invalid/r.git &&
  g -C "$tmp/badbool" config push.followTags maybe &&
  mkdir -p "$tmp/dotdot/.git/remotes" "$tmp/dotone/.git/remotes" &&
  printf 'Push: refs/heads/feat:refs/heads/main\n' > "$tmp/dotdot/.git/remotes/..x" &&
  printf 'Push: refs/heads/feat:refs/heads/main\n' > "$tmp/dotone/.git/remotes/.x" &&
  printf '[remote "origin"\n' >> "$tmp/broken/.git/config" || fail "setting up the legacy remotes failed"
# noawk: an awk that fails, in front of the real one.
mkdir "$tmp/noawk" && printf '#!/bin/sh\nexit 1\n' > "$tmp/noawk/awk" && chmod +x "$tmp/noawk/awk" ||
  fail "setting up noawk failed"
tracking=$tmp/tracking
g clone -q "$upmain" "$tracking" &&
  g -C "$tracking" config branch.feat.remote origin &&
  g -C "$tracking" config branch.feat.merge refs/heads/main &&
  g -C "$tracking" config push.default tracking || fail "setting up tracking failed"

n=0
# run WANT COMMAND [CWD [TOOL]]: COMMAND is already JSON-escaped.
run() {
  n=$((n + 1))
  printf '{"session_id":"t","transcript_path":"t","cwd":"%s","hook_event_name":"PreToolUse","tool_name":"%s","tool_input":{"command":"%s","description":"d"}}' \
    "${3:-$onfeat}" "${4:-Bash}" "$2" | sh "$hook" 2>"$tmp/err"
  expect "$1" $? "$2"
}
# raw WANT INPUT: INPUT is fed as it is, for the cases where the JSON itself is unusual.
raw() {
  n=$((n + 1))
  printf '%s' "$2" | sh "$hook" 2>"$tmp/err"
  expect "$1" $? "$2"
}
expect() {
  [ "$2" -eq "$1" ] || fail "$3: exit $2, want $1 (stderr: $(cat "$tmp/err"))"
  if [ "$1" -eq 2 ]; then
    [ "$(grep -c '' "$tmp/err")" -eq 1 ] || fail "$3: the reason is not one line: $(cat "$tmp/err")"
  fi
}
refused() { run 2 "$@"; }
allowed() { run 0 "$@"; }

# Pushes whose destination is main.
refused 'git push' "$onmain"
refused 'git push origin' "$onmain"
refused 'git push -u origin' "$onmain"
refused 'git push --set-upstream origin' "$onmain"
refused 'git push origin HEAD' "$onmain"
refused 'git push origin @' "$onmain"
refused 'git push origin main'
refused 'git push origin MAIN'
refused 'git push origin \"main\"'
refused "git push origin 'main'"
refused 'git push origin HEAD:refs/heads/main'
refused 'git push origin HEAD:main'
refused 'git push origin my-branch:main'
refused 'git push origin :main'
refused 'git push origin refs/heads/main'
refused 'git push origin heads/main'
refused 'git push origin --delete main'
refused 'git push origin main 2>&1'
refused 'git push' "$upmain"
refused 'git -c push.default=matching push'
refused "git -C $onmain push"
refused "git --git-dir=$onmain/.git push"
refused "cd $onmain && git push"
refused 'git push origin :'
refused "git push origin 'refs/heads/*:refs/heads/*'"
# Everything at once, or tags.
refused 'git push --mirror origin'
refused 'git push --all origin'
refused 'git push --branches origin'
refused 'git push --tags'
refused 'git push origin --tags'
refused 'git push --follow-tags origin my-branch'
refused 'git -c push.followTags=true push origin my-branch'
run 2 'git push origin feat' "$follow"
run 2 'git push -u origin feat' "$follow"
run 2 'git push' "$follow"
run 2 'git push origin' "$follow"
run 2 'git -c push.followTags=true push'
run 0 'git push --no-follow-tags origin feat' "$follow"
run 0 'git push --no-follow-tag origin feat' "$follow"
run 0 'git push --no-fol origin feat' "$follow"
run 2 'git push --no-fo origin feat' "$follow"
run 2 'git push origin feat' "$mapped"
run 2 'git push origin HEAD' "$mapped"
run 0 'git push origin feat:feat' "$mapped"
run 2 'git push' "$tmp/bare"
run 2 'git push origin' "$tmp/bare"
run 2 'git push' "$tmp/two"
run 2 'git push' "$tmp/odd"
run 2 'git push --repo=origin feat' "$mapped"
refused 'git -c remote.origin.push=refs/heads/my-branch:refs/heads/main push origin my-branch'
run 0 'git push' "$tmp/falsekeys"
run 0 'git push origin feat' "$tmp/falsekeys"
run 2 'git push up feat' "$tmp/legacy"
run 2 'git push origin feat:feat' "$tmp/legacy"
run 2 'git push up' "$tmp/oldbranch"
run 2 'git push origin feat' "$upmain"
run 2 'git push origin HEAD' "$upmain"
run 2 'git push -u origin feat' "$upmain"
run 0 'git push origin feat:feat' "$upmain"
run 2 'git push origin feat' "$tracking"
# A bare push goes there too, however the upstream names the branch and without a copy of it here.
for m in main heads/main refs/heads/MAIN tags/v9 refs/tags/v9; do
  g -C "$tracking" config branch.feat.merge "$m" || fail "setting up the upstream $m failed"
  run 2 'git push' "$tracking"
  run 2 'git push origin' "$tracking"
done
g -C "$tracking" config branch.feat.merge refs/heads/main && g -C "$tracking" update-ref -d refs/remotes/origin/main ||
  fail "setting up an upstream without a copy failed"
run 2 'git push' "$tracking"
g -C "$tracking" config branch.feat.merge feat || fail "setting up the upstream feat failed"
run 0 'git push' "$tracking"
run 2 'git -c branch.feat.merge=main push' "$tracking"
run 2 'git -c push.default=upstream -c branch.my-branch.merge=main push'
run 0 'git -c push.default=current -c branch.my-branch.merge=main push'
run 0 'git -c push.default=upstream -c branch.my-branch.merge=my-branch push'
# An upstream that the command may set before the push, however it names main.
for c in 'git branch -u origin/main' 'git branch -qumain' 'git branch --set-upstream-to=origin/main' \
  'git branch -u origin' 'git branch -u origin/HEAD' '(git branch -u $up)' 'sh -c \"git branch -u origin\"' \
  'git fetch -q --set-upstream origin main' 'git fetch --set-upstream origin +main' 'git pull --set-upstream origin main:' \
  'echo main | git fetch --set-upstream --stdin origin' 'echo origin/main | xargs git branch -u' \
  'git branch -f feat origin/main' 'git branch -C tomain feat' 'git branch --force feat origin/main' \
  'git branch --copy tomain feat' 'git worktree add -B feat ../wt origin/main' 'git branch -u origin/feat'; do
  run 2 "$c; git push" "$tracking"
  run 2 "$c; git push origin feat" "$tracking"
  run 0 "$c; git push origin feat:feat" "$tracking"
done
for c in 'git fetch origin main' 'git pull --ff-only origin main' 'git fetch --server-option=x origin main' \
  'git branch -d old/main' 'git branch -vv'; do
  run 0 "$c && git push" "$tracking"
  run 0 "$c && git push origin feat" "$tracking"
done
# It decides nothing under the default push.default.
allowed 'git branch -u origin/main main && git push'
allowed 'git branch -u origin/main && git push origin my-branch'
allowed 'git fetch --set-upstream origin main && git push origin HEAD'
allowed 'git worktree add ../wt origin/main && git push -u origin my-branch'
refused 'git branch -u origin/main && git -c push.default=upstream push'
run 2 'git checkout -b new origin/main && git push origin new' "$tracking"
run 2 'git branch new origin/main && git push origin new' "$tracking"
run 0 'git checkout -b new origin/main && git push origin new:new' "$tracking"
# A tag or a remote named like the branch makes git print the branch as heads/<name>.
g -C "$tracking" config branch.feat.merge main && g -C "$tracking" tag feat || fail "setting up the tag feat failed"
run 2 'git push' "$tracking"
g -C "$tracking" tag -d feat >/dev/null && g -C "$tracking" remote add feat https://example.invalid/r.git &&
  g -C "$tracking" symbolic-ref refs/remotes/feat/HEAD refs/remotes/feat/x &&
  g -C "$tracking" update-ref refs/remotes/feat/x HEAD || fail "setting up the remote feat failed"
run 2 'git push' "$tracking"
g -C "$tracking" checkout -q -B main && g -C "$tracking" config push.default current && g -C "$tracking" tag main ||
  fail "setting up the tag main failed"
run 2 'git push' "$tracking"
# git configuration or another repository through environment variables.
refused 'GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=remote.origin.mirror GIT_CONFIG_VALUE_0=true git push'
refused 'env GIT_CONFIG_PARAMETERS=x git push origin my-branch'
refused 'export GIT_CONFIG_COUNT=1; git push origin my-branch'
refused 'GIT_CONFIG_GLOBAL=/tmp/c git push origin my-branch'
refused 'GIT_DIR=/tmp/x git push origin my-branch'
refused 'git_work_tree=x git push origin my-branch'
run 2 '$env:GIT_CONFIG_COUNT=1; git push origin my-branch' "$onfeat" PowerShell
run 2 'Set-Item env:GIT_DIR x; git push origin my-branch' "$onfeat" PowerShell
allowed 'GIT_TRACE=1 git push origin my-branch'
allowed 'MY_GIT_DIR=1 git push origin my-branch'
refused 'GIT_DIR=/tmp/x git status'
refused 'GIT_CONF\\\nIG_COUNT=1 GIT_CONF\\\nIG_KEY_0=remote.origin.mirror GIT_CONF\\\nIG_VALUE_0=true git push'
refused 'env GIT_\"DIR\"=/tmp/x git push origin my-branch'
refused "env GIT_'DIR'=/tmp/x git push origin my-branch"
refused 'GIT_DIR=/tmp/x git st'
run 2 '$env:GIT_`DIR=\"x\"; git push origin my-branch' "$onfeat" PowerShell
allowed 'git log --merges'
allowed 'GIT_TERMINAL_PROMPT=0 GIT_AUTHOR_NAME=t git push origin my-branch'
# A name built at run time leaves a fragment; a join must not glue a comment onto the next line.
refused 'suffix=DIR; export \"GIT_$suffix=/tmp/x\"; git push origin my-branch'
refused 'printf -v \"GIT_D${x}\" y; git push origin my-branch'
run 2 '[Environment]::SetEnvironmentVariable(\"GIT_\" + \"DIR\", \"x\"); git push origin my-branch' "$onfeat" PowerShell
refused 'git status # a\\\nGIT_DIR=/tmp/x git push origin my-branch'
refused 'printf %s path\\\\\nGIT_DIR=/tmp/x git push origin my-branch'
refused 'GIT_DIR=/tmp/x git push origin my-branch # \\'
# The home directory holds the global configuration.
refused 'HOME=/tmp/h git push origin my-branch'
refused 'env XDG_CONFIG_HOME=/tmp/c git push origin my-branch'
run 2 '$env:USERPROFILE=\"C:\\x\"; git push origin my-branch' "$onfeat" PowerShell
refused 'export HOME; git push origin my-branch'
refused 'printf -v HOME /tmp/h; git push origin my-branch'
run 2 'Set-Item -Path env:HOME -Value C:\\x; git push origin my-branch' "$onfeat" PowerShell
run 2 '[Environment]::SetEnvironmentVariable(\"home\", \"x\"); git push origin my-branch' "$onfeat" PowerShell
refused 'home=/tmp/h git push origin my-branch'
refused 'unset HOME; git push origin my-branch'
refused 'read -r HOME < f; git push origin my-branch'
refused 'set -a; : \"${XDG_CONFIG_HOME:=/tmp/c}\"; git push origin my-branch'
run 2 '${env:HOME} = \"C:/t\"; git push origin my-branch' "$onfeat" PowerShell
run 2 '$env:HOME += \"/t\"; git push origin my-branch' "$onfeat" PowerShell
run 2 'Remove-Item Env:\\HOME; git push origin my-branch' "$onfeat" PowerShell
run 2 'Clear-Item Env:XDG_CONFIG_HOME; git push origin my-branch' "$onfeat" PowerShell
run 2 'New-Item -Path Env: -Name HOME -Value x; git push origin my-branch' "$onfeat" PowerShell
refused 'env -u XDG_CONFIG_HOME git push origin my-branch'
refused 'env --unset=HOME git push origin my-branch'
run 2 'Set-Item -LiteralPath Environment::XDG_CONFIG_HOME -Value C:/t; git push origin my-branch' "$onfeat" PowerShell
run 2 'Push-Location Env:; Set-Item XDG_CONFIG_HOME C:/t; Pop-Location; git push origin my-branch' "$onfeat" PowerShell
run 2 'Get-Item Env:XDG_CONFIG_HOME | Set-Item -Value C:/t; git push origin my-branch' "$onfeat" PowerShell
refused 'env -i PATH=/usr/bin -u HOME git push origin my-branch'
# Every way to set a home variable that is not a read, with git in the command.
refused 'HOMEDRIVE=D: git push origin my-branch'
run 2 '$env:HOMEPATH = \"\\x\"; git push origin my-branch' "$onfeat" PowerShell
refused 'v=HOME; export \"$v=/tmp/h\"; git push origin my-branch'
refused 'declare -n r=HOME; r=/tmp/h; git push origin my-branch'
refused 'mapfile -t HOME < f; git push origin my-branch'
refused 'readarray -t XDG_CONFIG_HOME < f; git push origin my-branch'
refused 'export {HOME,X}=/tmp/h; git push origin my-branch'
refused '(( HOME = 0 )); git push origin my-branch'
refused 'let \"HOME = 0\"; git push origin my-branch'
refused '(( x-home=1 )); git push origin my-branch'
refused '(( x-home++ )); git push origin my-branch'
refused 'export $1HOME=/tmp/h; git push origin my-branch'
refused 'export H\"\"OME=/tmp/h; git push origin my-branch'
refused 'export ${x:-HOME}=/tmp/h; git push origin my-branch'
run 2 '$env:HOME, $x = \"C:/t\", 1; git push origin my-branch' "$onfeat" PowerShell
run 2 'Start-Process git -ArgumentList push,origin,my-branch -Environment @{ HOME = \"C:/t\" } -Wait' "$onfeat" PowerShell
run 2 'Set-Variable -Name env:HOME -Value C:/t; git push origin my-branch' "$onfeat" PowerShell
# Accepted refusals: a mention that is not a read, beside git.
refused 'git log --grep=home=pool; git push origin my-branch'
refused 'grep -v HOME notes.txt; git push origin my-branch'
refused 'git push origin my-branch # HOME points to the cache'
refused 'git commit -m \"docs: unset HOME is refused\"'
refused 'rg GIT_CONFIG_COUNT internal/'
allowed 'git log -- lib/home.dart lib/home-screen; git push origin feat/home-screen'
# Reads, other variables and a mention are not a change; without git, a home change is no concern.
allowed 'echo $HOME ${HOME} ${HOME:-/tmp} && git push origin my-branch'
allowed 'GRADLE_USER_HOME=/tmp/g ANDROID_HOME=/opt/sdk git push origin my-branch'
allowed 'HOME=/tmp/h flutter build apk --release'
run 0 'Write-Output $env:USERPROFILE; git push origin my-branch' "$onfeat" PowerShell
run 0 'Get-Item env:USERPROFILE; git push origin my-branch' "$onfeat" PowerShell
run 0 'Test-Path Env:/USERPROFILE; git push origin my-branch' "$onfeat" PowerShell
run 0 'git diff --stat | Set-Content -LiteralPath /home/ci/diff.txt; git push origin my-branch' "$onfeat" PowerShell
run 0 'Get-ChildItem (Join-Path $env:USERPROFILE .gradle); Set-Content -LiteralPath b.txt -Value ok; git push origin my-branch' "$onfeat" PowerShell
allowed 'GIT_LITERAL_PATHSPECS=1 git diff -- lib/l10n'
allowed 'git log --grep=GIT_TRACE'
# A name in pieces that an empty expansion, a quote, an escape or cmd's ^ joins again.
refused 'export $1GIT_CONFIG_COUNT=1 $1GIT_CONFIG_KEY_0=remote.origin.mirror $1GIT_CONFIG_VALUE_0=true; git push'
refused 'export $e\"GIT_DIR\"=/tmp/x; git push origin my-branch'
refused 'export G\\IT_CONFIG_COUNT=1 G\\IT_CONFIG_KEY_0=remote.origin.mirror G\\IT_CONFIG_VALUE_0=true; git push'
refused 'env G\\IT_DIR=/tmp/x git push origin my-branch'
refused 'export HO\\ME=/tmp/h; git push origin my-branch'
refused 'HOME=/tmp/h g\\it push origin my-branch'
refused 'G\\\nIT_DIR=/tmp/x git push origin my-branch'
refused 'HO\\\nME=/tmp/h git push origin my-branch'
refused 'export G{,}IT_CONFIG_COUNT=1 G{,}IT_CONFIG_KEY_0=remote.origin.mirror G{,}IT_CONFIG_VALUE_0=true; git push'
refused 'export GIT_{TRACE,DIR}=/tmp/x; git push origin my-branch'
refused 'export {HO,}ME=/tmp/h; git push origin my-branch'
refused 'echo $GIT_DIR; git status'
run 2 'Write-Output $env:GIT_DIR; git status' "$onfeat" PowerShell
run 2 '$env:GIT_DIR <##> = \"x\"; git push origin my-branch' "$onfeat" PowerShell
run 2 '$env:HOME <# c #> = \"C:/t\"; git push origin my-branch' "$onfeat" PowerShell
run 2 'foreach ($env:HOME in \"C:/t\") { git push origin my-branch }' "$onfeat" PowerShell
run 2 'rmdir env:HOME; git push origin my-branch' "$onfeat" PowerShell
run 2 'rd env:HOME; git push origin my-branch' "$onfeat" PowerShell
run 2 'Microsoft.PowerShell.Management\\Set-Item env:HOME C:/t; git push origin my-branch' "$onfeat" PowerShell
refused 'git envship'
refused 'LC_ALL=x git --config-env=alias.ship=LC_ALL ship'
refused 'git --config-env push.followTags=LC_ALL push origin my-branch'
run 2 'git push origin feat' "$tmp/badbool"
run 2 "git -C ../legacy push up feat" "$tmp/falsekeys"
allowed 'ls /home && git status'
allowed 'git add home/ src/home'
run 0 'Get-ChildItem C:\\src\\home\\lib; git status' "$onfeat" PowerShell
allowed 'cat .git_archival.txt docs/git_notes.md; git status'
refused 'export G$()IT_DIR=/tmp/x; git push origin my-branch'
refused 'export G`true`IT_DIR=/tmp/x; git push origin my-branch'
run 2 'set -Name env:HOME -Value C:/t; git push origin my-branch' "$onfeat" PowerShell
run 2 'clc env:HOME; git push origin my-branch' "$onfeat" PowerShell
run 2 'New-PSDrive -Name E2 -PSProvider Environment -Root \"\"; Set-Item E2:HOME C:/t; git push origin my-branch' "$onfeat" PowerShell
run 2 'mount E2 Environment \"\"; Set-Item E2:HOME C:/t; git push origin my-branch' "$onfeat" PowerShell
run 2 'Set-Item Env:/GIT_CONFIG_COUNT 1; git push origin my-branch' "$onfeat" PowerShell
run 2 'Set-Item Env:\\GIT_DIR x; git push origin my-branch' "$onfeat" PowerShell
run 0 'Write-Output $env:USERPROFILE, $env:APPDATA; git status' "$onfeat" PowerShell
run 2 '$env:HOME, $x = \"C:/t\", 1; git status' "$onfeat" PowerShell
run 2 '\"G$(($null))IT_DIR\" | Out-Null; [Environment]::SetEnvironmentVariable(\"G$(($null))IT_DIR\", \"x\"); git status' "$onfeat" PowerShell
# A name stuck to an option, a cleared environment, more pieces, and escapes beside git.
refused 'printf -vHOME /tmp/h; git push origin my-branch'
refused 'env -uHOME git push origin my-branch'
refused 'env -uXDG_CONFIG_HOME git push origin my-branch'
refused 'env -SGIT_DIR=/tmp/x git push origin my-branch'
refused 'env -i git push origin my-branch'
refused 'env - PATH=/usr/bin git push origin my-branch'
refused 'sudo -H git push origin my-branch'
refused 'su - -c \"git push origin my-branch\"'
allowed 'env FOO=1 git status && sudo -u ci true'
refused 'export G$( (:) )IT_DIR=/tmp/x; git push origin my-branch'
refused 'export H$( (:) )OME=/tmp/h; git push origin my-branch'
refused 'export \"G\"{,}\"IT_DIR=/tmp/x\"; git push origin my-branch'
refused 'export G${x,}IT_DIR=/tmp/x; git push origin my-branch'
refused 'export H${x//,}OME=/tmp/h; git push origin my-branch'
refused 'cmd /c \"set GI%PATH:~0,0%T_DIR=x&& git push origin my-branch\"'
refused 'export $'"'"'\\x47IT_DIR=/tmp/x'"'"'; git push origin my-branch'
refused 'export $'"'"'H\\x4fME=/tmp/h'"'"'; git push origin my-branch'
refused 'export G{I..I}T_DIR=/tmp/x; git push origin my-branch'
allowed 'git commit -m $'"'"'one\\ntwo'"'"''
allowed 'for i in {1..3}; do git status; done'
refused 'git h git push origin my-branch'
run 2 'git push --repo=x origin my-branch' "$mapped"
run 2 'git push --repo=x origin' "$onmain"
run 2 'git push ..x feat' "$tmp/dotdot"
# A [ in the repository's path is not a pattern that finds a sibling folder instead. Git Bash does
# not convert a path with a [ for git, so the case runs elsewhere.
case $(uname -s) in
  MINGW* | MSYS* | CYGWIN*) ;;
  *)
    mkdir -p "$tmp/br/x/.git/remotes" "$tmp/br/[x]" && g -C "$tmp/br/[x]" init -q &&
      g -C "$tmp/br/[x]" checkout -q -b feat && g -C "$tmp/br/[x]" commit -q --allow-empty -m init &&
      mkdir -p "$tmp/br/[x]/.git/remotes" &&
      printf 'Push: refs/heads/feat:refs/heads/main\n' > "$tmp/br/[x]/.git/remotes/up" ||
      fail "setting up br failed"
    run 2 'git push up feat' "$tmp/br/[x]"
    ;;
esac
run 2 'git push .x feat' "$tmp/dotone"
run 2 'git push origin feat' "$tmp/broken"
# A Go table test written through a quoted heredoc, beside git.
allowed 'cat > c_test.go <<'"'"'EOF'"'"'\nvar a = []string{\"a\", \"b\"}\nvar b = []string{\"a\", \"b\"}\nvar c = []string{\"a\", \"b\"}\nvar d = []string{\"a\", \"b\"}\nvar e = []string{\"a\", \"b\"}\nEOF\ngit add c_test.go'
# cmd's %...% stops at a statement, an unclosed $( keeps the rest, quoted blanks in a group count.
refused 'a=%;HOME=/tmp/h;b=%;git push origin my-branch'
refused 'a=%\nHOME=/tmp/h\nb=%\ngit push origin my-branch'
refused 'git commit -m '"'"'handle a lone $( in templates'"'"' && export G$(:)IT_DIR=/tmp/x && git push origin my-branch'
refused 'echo '"'"'$('"'"'; export H$(:)OME=/tmp/h; git push origin my-branch'
refused 'export G{\"x y\",I}T_DIR=/tmp/x; git push origin my-branch'
refused 'export G{x\\ y,I}T_DIR=/tmp/x; git push origin my-branch'
refused 'export H{\"x y\",O}ME=/tmp/h; git push origin my-branch'
refused 'export G${x}{I,}${x}T_DIR=/tmp/x; git push origin my-branch'
refused 'export G$(: \")\")IT_DIR=/tmp/x; git push origin my-branch'
run 2 '$env:HOME,\n$x = \"C:/t\", 1; git push origin my-branch' "$onfeat" PowerShell
run 2 '$env:HOME, <#;#> $x = \"C:/t\", 1; git push origin my-branch' "$onfeat" PowerShell
# The markers read the joined lines too, and an escaped quote inside $'...'.
refused 'export $\\\n'"'"'\\x47IT_DIR=/tmp/x'"'"'; git push origin my-branch'
refused 'export G{I.\\\n.I}T_DIR=/tmp/x; git push origin my-branch'
refused 'source /dev/stdin <<< $'"'"'x=\\'"'"'1\\'"'"'; export \\x47IT_DIR=/tmp/x'"'"'; git push origin my-branch'
refused 'export G${x}{I..I}${x}T_DIR=/tmp/x; git push origin my-branch'
refused 'export G$(case a in a) ;; esac)IT_DIR=/tmp/x; git push origin my-branch'
refused 'sudo -u ci -H git push origin my-branch'
refused 'su ci -c \"git push origin my-branch\"'
refused 'doas git push origin my-branch'
refused 'env --ignore-env git push origin my-branch'
# Ordinary Go and shell work beside git.
allowed 'go test -run TestParse/single-digit_input ./...'
allowed 'env CGO_ENABLED=0 go build -trimpath ./... && git status'
allowed 'env GOFLAGS=-mod=mod go test -timeout 60s ./... && git status'
allowed 'cat > Dockerfile <<'"'"'EOF'"'"'\nFROM golang:1.22\nENV CGO_ENABLED=0\nRUN go build -trimpath -o /app .\nEOF\ngit add Dockerfile'
allowed 'git ls-files -z | while IFS= read -r -d $'"'"'\\0'"'"' f; do echo \"$f\"; done'
allowed 'ls C:/git_work; git status'
allowed 'scp host:/git_backup . && git status'
# gh: a stub that lists aliases, in front of any real one.
mkdir "$tmp/ghbin" && cat > "$tmp/ghbin/gh" <<'EOG' && chmod +x "$tmp/ghbin/gh" || fail "setting up gh failed"
#!/bin/sh
[ "$1 $2" = "alias list" ] || exit 1
cat <<'EOL'
co: pr checkout
many: |-
    pr merge
pr zap: pr merge --auto
rel: release create v9
esc: "!echo \"a\" \ngit push origin main"
quo: '!echo ''a'' && git push origin main'
sh1: '!git push origin main'
ship: pr merge --auto
EOL
EOG
g -C "$tmp/onfeat" config alias.co checkout || fail "setting up alias co failed"
oldpath=$PATH
PATH=$tmp/ghbin:$PATH; export PATH
# Words in pieces, settings and branches changed earlier in the command, aliases of gh, and commands
# that git, gh, env or cmd run from a value.
refused 'g'"'"''"'"'it pu'"'"''"'"'sh origin my-branch:main'
refused 'g\"\"it pu\"\"sh origin my-branch:main'
refused 'g\\it pu\\sh origin my-branch:main'
refused 'export G\"\"IT_DIR=x; g\"\"it pu\"\"sh origin my-branch'
refused 'g${x}it pu${x}sh origin my-branch:main'
refused 'g$1it pu$1sh origin my-branch:main'
refused 'g$(:)it pu$(:)sh origin my-branch:main'
refused 'g``it pu``sh origin my-branch:main'
refused 'g{i..i}t pu{s..s}h origin my-branch:main'
refused '$'"'"'\\x67it'"'"' $'"'"'pu\\x73h'"'"' origin my-branch:main'
run 2 'g`it pu`sh origin my-branch:main' "$onfeat" PowerShell
refused 'git config remote.origin.mirror true && git push'
refused 'git config push.followTags true && git push origin my-branch'
refused 'git config remote.origin.push refs/heads/feat:refs/heads/main && git push origin my-branch'
refused 'bash -c '"'"'git config push.followTags true'"'"' && git push origin my-branch'
refused 'printf x >> .git/config; git push origin my-branch'
refused 'git checkout main && git merge feat && git push'
refused 'git switch main; git push origin HEAD'
refused 'git branch -M main && git push -u origin HEAD'
refused 'git config alias.ship \"push origin main\" && git ship'
refused 'gh rel'
refused 'gh ship'
refused 'gh sh1'
refused 'gh alias set rel \"release create v9\" && gh rel'
refused 'git -c core.editor=\"git push origin main;:\" commit --allow-empty'
refused 'git -c core.pager=\"git push origin main\" log'
refused 'git -c sequence.editor=\"git push origin main\" rebase -i x'
refused 'git -c core.sshCommand=\"git push origin main\" fetch'
refused 'env $1X=y git push origin main'
refused 'cmd /c \"git pu^sh origin main\"'
refused 'env -S'"'"'git push origin main'"'"''
refused 'env -S '"'"'git push origin main'"'"''
run 2 'git push --repo=x origin' "$onmain" Bash
refused 'EDITOR=\"git push origin my-branch:main;:\" git commit --allow-empty'
refused 'export VISUAL=\"git push origin my-branch:main;:\"; git commit'
run 2 '$env:EDITOR = \"git push origin my-branch:main\"; git commit' "$onfeat" PowerShell
refused 'GH_PAGER='"'"'git push origin main'"'"' gh pr list'
refused 'git rebase --exec '"'"'git push origin main'"'"' x'
refused 'git submodule foreach '"'"'git push origin main'"'"''
refused 'git bisect run git push origin main'
refused 'gh pr $x merge --auto'
refused '$SHELL -c '"'"'git push origin main'"'"''
# More spellings of the same.
refused 'git {push,origin,feat:main}'
refused '{git,push,origin,feat:main}'
refused 'git push origin {feat,main}'
refused 'git push origin my-branch:{x,main,y}'
refused 'git push origin {m..m}ain'
refused 'git${x} push origin main'
refused '${x}git push origin main'
refused '${GIT:-git} push origin main'
refused '${x:-git push origin main}'
refused 'gi$'"'"'t'"'"' pu$'"'"'sh'"'"' origin main'
refused 'gi$'"'"'\\164'"'"' push origin main'
refused '$'"'"'\\u0067it'"'"' push origin main'
refused 'b$1ash -c '"'"'git push origin main'"'"''
refused 'e${x}nv git push origin main'
refused '/usr/bin/gi[t] push origin main'
refused '/usr/bin/g?t push origin main'
refused 'git commit -m `date` && git push origin main'
refused 'cmd /c \"git commit -m a^\" & git push origin main\"'
refused 'cmd /c \"echo ^\\\" & git push origin main\"'
refused 'cmd /c \"g^it p^ush origin main\"'
refused 'cmd /c \"set EDITOR=git push origin main&& git commit\"'
refused 'env -iS'"'"'git push origin main'"'"''
refused 'env --split-string='"'"'git push origin main'"'"''
refused 'env --split-string '"'"'git push origin main'"'"''
refused 'env -S '"'"'X=1 git push'"'"' origin main'
refused 'eval '"'"'git config push.followTags true'"'"'; git push origin my-branch'
refused '(git config push.followTags true); git push origin my-branch'
refused 'x=$(git config push.default matching); git push'
refused 'git config set push.followTags true && git push origin my-branch'
refused 'git config --add push.followTags true && git push origin my-branch'
refused 'git config --unset push.default && git push'
refused 'git config --edit; git push origin my-branch'
refused 'git -C . config push.followTags true && git push origin my-branch'
refused 'git remote add --mirror=push up u && git push up'
refused 'git remote rename origin up && git push up feat'
refused 'cp evil .git/config && git push origin my-branch'
refused 'sed -i s/a/b/ ~/.gitconfig; git push origin my-branch'
refused 'git config alias.c '"'"'checkout main'"'"' ; git c && git push'
refused 'git config core.editor '"'"'git push origin main;:'"'"' && git commit'
refused 'git config core.editor '"'"'git push origin main;:'"'"''
refused 'git checkout -t origin/main && git push'
refused 'git checkout - && git push'
refused 'git checkout -q main 2>/dev/null && git push'
refused 'git checkout -B main && git push'
refused 'git checkout main >/dev/null 2>&1; git push origin HEAD'
refused 'git checkout main && git push origin @'
refused 'git checkout \"$b\" && git push'
refused 'git symbolic-ref HEAD refs/heads/main && git push'
refused 'bash -c '"'"'git checkout main'"'"' && git push'
refused 'gh ship 12'
refused 'gh alias set -s t '"'"'git push origin main'"'"''
refused 'gh alias set t '"'"'!git push origin main'"'"''
refused 'gh alias set t '"'"'pr merge --admin'"'"''
refused 'gh alias import a.yml && gh t'
refused 'GH_CONFIG_DIR=/tmp/x gh t'
refused 'git rebase -x '"'"'git push origin main'"'"' x'
refused 'git rebase -x'"'"'git push origin main'"'"' x'
refused 'git rebase --exec='"'"'git push origin main'"'"' x'
run 2 'Set-Item Env:EDITOR '"'"'git push origin main'"'"'; git commit' "$onfeat" PowerShell
run 2 '$env:PAGER='"'"'git push origin main'"'"'; git log' "$onfeat" PowerShell
run 2 'cmd /c '"'"'git pu^sh origin main'"'"'' "$onfeat" PowerShell
run 2 '& $git push origin main' "$onfeat" PowerShell
run 2 'git checkout main; git push' "$onfeat" PowerShell
refused 'gh pr zap 3'
refused 'gh many'
refused 'gi$\"t\" pu$\"sh\" origin main'
# Ordinary commands beside them stay allowed.
allowed 'git status && git diff --stat'
allowed 'git checkout -b x origin/main && git commit -m \"a b\" && git push -u origin x'
allowed 'git checkout -b x && git push -u origin HEAD'
allowed 'git switch -c x && git push'
allowed 'git checkout main -- README.md && git commit -am x && git push'
allowed 'git checkout -- . && git push origin my-branch'
allowed 'git checkout main && git pull origin main && git checkout -b y && git push -u origin HEAD'
allowed 'git checkout main && git pull --ff-only; git branch -d feat'
allowed 'git branch -m newname && git push -u origin newname'
allowed 'git config user.email a@example.com && git commit -m x && git push origin my-branch'
allowed 'git config --get remote.origin.url && git push origin my-branch'
allowed 'git config user.name && git push origin my-branch'
allowed 'git config --list 2>/dev/null | head -3; git push origin my-branch'
allowed 'git remote add up https://example.invalid/u.git && git push origin my-branch'
allowed 'git remote -v && git push origin my-branch'
allowed 'cat .git/config && git push origin my-branch'
allowed 'git -c user.name=\"Git Push Bot\" -c user.email=t@example.com commit -m x'
allowed 'git -c core.editor=true rebase --continue'
allowed 'git -c core.autocrlf=false diff --check'
allowed 'git rebase --exec '"'"'go test ./...'"'"' origin/main'
allowed 'git rebase -x \"make test\" main && git push origin my-branch'
allowed 'git submodule update --init --recursive'
allowed 'git submodule foreach '"'"'git status'"'"''
allowed 'git bisect run go test ./...'
allowed 'for f in $(git ls-files '"'"'*.go'"'"'); do gofmt -l \"$f\"; done'
allowed 'for i in {1..3}; do git fetch origin; done'
allowed 'git add {a,b}.go && git commit -m \"feat: {a,b}\" && git push origin my-branch'
allowed 'mkdir -p src/{cmd,internal}/{a,b} && git add src'
allowed 'X=${Y:-1} git log -1'
allowed 'cd \"${DIR:-.}\" && git status'
allowed 'cd ${DIR} && git status'
allowed 'echo \"tag: ${TAG}\" && git status'
allowed 'git log --format='"'"'%h %s'"'"' -3 | awk '"'"'{print $1, $2}'"'"''
allowed 'git log --format=%H -1 | xargs -I{} echo {}'
allowed 'git show HEAD:a.go | sed -n '"'"'1,40p'"'"' | grep -n \"func ${NAME}\"'
allowed 'git rev-parse HEAD^{tree} HEAD~1^{commit}'
allowed 'git diff HEAD^ HEAD -- '"'"'*.go'"'"''
allowed 'git stash && git pull --rebase origin main && git stash pop && git push origin my-branch'
allowed '[ -n \"$(git status --porcelain)\" ] && echo dirty'
allowed '[[ $(git branch --show-current) == feat* ]] && echo push'
allowed 'if [ \"$1\" = push ]; then git status; fi'
allowed 'case $x in push) git status ;; *) echo push ;; esac'
allowed 'case \"$a\" in *.go|*.mod) echo merge ;; esac; git status'
allowed 'echo `git rev-parse HEAD` && git push origin my-branch'
allowed 'echo $'"'"'a\\tb'"'"' && printf $'"'"'\\n'"'"' && git status'
allowed 'printf $'"'"'\\x1b[31mred\\x1b[0m'"'"''
allowed 'echo \"the flag$x and gi$y\"'
allowed 'grep -rn '"'"'msg{'"'"' . ; echo \"log$n\"'
allowed 'rg \"g{1,2}it\" src'
allowed 'echo \"${PREFIX}sh\" && git status'
allowed 'ls /opt/git${V}/bin'
allowed 'docker run --rm -v \"$PWD:/w\" golang:1.26 sh -c '"'"'go test ./... && git status'"'"''
allowed 'bash -c '"'"'git switch -c z'"'"' && git push origin my-branch'
allowed 'bash -lc \"cd /tmp && git clone https://example.invalid/r.git\"'
allowed 'EDITOR=true git commit --amend --no-edit'
allowed 'PAGER=cat git log -3'
allowed 'GH_PAGER= gh pr view 3'
allowed 'PAGER='"'"'less -R'"'"' git log'
allowed 'gh pr create --title \"feat: push guard\" --body-file b.md'
allowed 'gh pr checks 91 --watch'
allowed 'gh pr merge 91 --merge --match-head-commit abc'
allowed 'gh issue list -R o/r --state open --json number,title --jq '"'"'.[]|\"\\(.number) \\(.title)\"'"'"''
allowed 'gh run view 12 --log-failed'
allowed 'gh search prs --author @me'
allowed 'gh co 12'
allowed 'gh alias list'
allowed 'gh alias set pv '"'"'pr view'"'"' && gh pr list'
allowed 'gh label create x --color ff0000'
allowed 'gh project item-list 3 --owner me'
allowed 'git lfs install && git push origin my-branch'
allowed 'python -c '"'"'import re; print(re.sub(\"g[i]t\", \"\", \"x\"))'"'"''
allowed 'find . -name '"'"'*.go'"'"' -exec grep -l push {} +'
allowed 'npm run build -- --tag=${T}'
allowed './scripts/*.sh arg; git status'
allowed '$GO test ./... && git status'
allowed '\"$BIN\" --version'
allowed 'env CGO_ENABLED=0 $GO build ./... && git add .'
allowed 'cmd /c \"dir ^& echo hi\" && git status'
allowed 'cat > x.sh <<'"'"'EOF'"'"'\n#!/bin/sh\ngit push origin ${BRANCH}\nEOF\nchmod +x x.sh && git add x.sh'
allowed 'gh pr comment 3 --body \"$(cat <<'"'"'EOF'"'"'\nFixed in abc: the `tag` case.\nEOF\n)\"'
allowed 'sed -i '"'"'s/a/b/'"'"' f && git diff && git commit -am \"x\" && git push origin HEAD'
run 0 'git status; if ($LASTEXITCODE -eq 0) { git push origin my-branch }' "$onfeat" PowerShell
run 0 '$b = git branch --show-current; Write-Output \"on ${b}\"' "$onfeat" PowerShell
run 0 'Get-ChildItem *.ps1 | ForEach-Object { $_.Name }; git status' "$onfeat" PowerShell
run 0 'git log -3 | ForEach-Object { \"push $($_)\" }' "$onfeat" PowerShell
run 0 '& \"C:\\Program Files\\Git\\cmd\\git.exe\" status' "$onfeat" PowerShell
run 0 '$x = @{ a = 1; b = 2 }; $x.a; git status' "$onfeat" PowerShell
run 0 '[Environment]::GetFolderPath('"'"'Desktop'"'"'); git status' "$onfeat" PowerShell
run 0 'git commit -m @'"'"'\nfix: a {b,c}\n'"'"'@' "$onfeat" PowerShell
run 0 'git rev-parse '"'"'HEAD^{commit}'"'"'' "$onfeat" PowerShell
run 0 'git checkout -b x; git add a.txt; git push -u origin x' "$onfeat" PowerShell
run 0 'gh pr view 3 --json title | ConvertFrom-Json | Select-Object title' "$onfeat" PowerShell
# Braces, git's own files, aliases and checkouts, as the review of #90 found them.
refused 'echo {a,'"'"'b}'"'"' ; git push origin my-branch:main'
refused 'mkdir -p {a,\"b}\"}; git push origin main; echo \"x\"'
refused 'env {git,push,origin,feat:main}'
refused 'if {git,push,origin,feat:main}; then :; fi'
refused 'sudo {git,push,origin,feat:main}'
refused 'X=1 {git,push,origin,feat:main}'
refused 'time {git,tag,v1}'
refused 'env {gh,release,create,v1}'
refused '{ git push origin main; }'
refused 'f(){ git push origin main; }; f'
refused 'git push origin {feat,\"main\"}'
refused 'git branch --format='"'"'%(refname:short)'"'"' | xargs -I{} git push origin {}'
refused 'git for-each-ref --format='"'"'%(refname:short)'"'"' refs/heads | xargs -I{} git push origin my-branch:{}'
refused 'gh pr list --json number -q '"'"'.[].number'"'"' | xargs -I{} gh pr merge {} --admin'
refused 'git push origin HEAD^{}:main'
refused 'git push origin HEAD^{commit}:refs/heads/main'
refused 'git push origin HEAD@{0}:main'
refused 'git push origin my-branch^{commit}:refs/tags/v1'
refused 'git checkout main -- && git push'
refused 'git checkout @{-1} && git push'
refused 'git -C . checkout main && git push'
refused 'git co main && git push'
refused 'gh esc'
refused 'gh quo'
refused 'gi$x push origin main'
refused 'bash -c \"g$'"'"'\\x69'"'"'t pu$'"'"'\\x73'"'"'h origin main\"'
refused 'printf x 2>/dev/null >.git/HEAD; git push origin my-branch'
refused 'sed -i.bak s/a/b/ .git/config && git push origin my-branch'
run 2 '[string]$x = '"'"'a'"'"'; git push origin main' "$onfeat" PowerShell
refused 'git checkout main && git -C ../onmain checkout x && git push'
refused 'git checkout main && git -C ../onmain push origin x; git push'
refused 'git -C ../onfeat checkout main && cd ../onfeat && git push'
allowed 'which -a git | grep '"'"'/git$'"'"' | head -1'
allowed 'apt list --installed | grep '"'"'^git$'"'"''
allowed 'rg '"'"'hg|git$'"'"' tools.txt'
allowed 'brew leaves | grep -q '"'"'^gh$'"'"' && echo installed'
allowed 'rg \"git$\" tools.txt'
run 0 'Get-Process | Where-Object { $_.Name -match '"'"'^git$'"'"' }' "$onfeat" PowerShell
allowed 'cat > x.sh <<'"'"'EOF'"'"'\nwhich -a git | grep '"'"'/git$'"'"' | head -1\nEOF\ngit add x.sh'
allowed '[[ $1 == push ]] && git status'
allowed 'if [[ \"$EVENT\" == release ]]; then git log -1; fi'
run 0 '[string]$mode = '"'"'release'"'"'; git status' "$onfeat" PowerShell
run 0 'git branch | ? name -eq release' "$onfeat" PowerShell
allowed './scripts/build-$OS.sh release && git status'
allowed './scripts/*.sh release; git status'
allowed 'go test ./internal/git/config/... && git push origin my-branch'
allowed 'gofmt -w internal/git/config.go && git add -A && git commit -m x && git push origin my-branch'
allowed 'npx prettier --write docs/git/config.md && git commit -am x && git push origin my-branch'
allowed 'cat .git/config 2>/dev/null; git push origin my-branch'
allowed 'cat .git/config > /tmp/x; git push origin my-branch'
allowed 'sed -n 1,20p .git/config; git push origin my-branch'
allowed 'awk '"'"'/url/'"'"' .git/config; git push origin my-branch'
allowed 'rm -f .git/HEAD.lock && git push origin my-branch'
allowed 'git co -b x && git push -u origin HEAD'
allowed 'git co x && git push'
allowed 'git config core.sparseCheckout true && git sparse-checkout set docs'
allowed 'git config merge.tool vimdiff && git mergetool'
allowed 'git config remote.origin.url > /dev/null && git push origin my-branch'
allowed 'git config remote.origin.url 2> /dev/null && git push origin my-branch'
allowed 'gh co 1; gh co 2; gh co 3; gh co 4; gh co 5; gh co 6; gh co 7'
allowed 'git -C ../onmain checkout main && git -C ../onmain pull && git push'
allowed 'find . -name x | xargs -I{} cp {} /tmp && git push origin my-branch'
allowed 'git push origin HEAD^{commit}:refs/heads/my-branch'
allowed 'git show HEAD@{1} HEAD^{tree}'
allowed 'f() { git status; }; f'
allowed 'if true; then { git status; git push origin my-branch; } fi'
refused 'git for-each-ref --format='"'"'%(refname:short)'"'"' refs/heads | xargs -I{} sh -c '"'"'git push origin {}'"'"''
refused 'git branch | xargs -I {} bash -c \"git push origin {}\"'
refused 'git checkout main -- 2>/dev/null && git push'
refused 'git checkout main -- > /dev/null 2>&1 && git push'
refused 'git checkout main > /dev/null && git push'
refused 'git config alias.gui '"'"'push origin HEAD:main'"'"' && git gui'
refused 'git config alias.send-email '"'"'push origin HEAD:main'"'"'; git send-email'
refused 'python3 -c \"open('"'"'.git/config'"'"','"'"'a'"'"').write('"'"'x'"'"')\"; git push origin my-branch'
refused 'node -e \"fs.appendFileSync('"'"'.git/config'"'"', '"'"'x'"'"')\" && git push origin my-branch'
refused 'gawk -i inplace '"'"'{print}'"'"' .git/config && git push origin my-branch'
refused 'gh pr merge 3 --{auto,merge}'
refused 'x=$'"'"'a\\'"'"'b'"'"'; g$'"'"'\\x69'"'"'t push origin main'
refused 'git$x pu$x'"'"''"'"'sh origin main'
refused 'ls | xargs gh api -X DELETE'
refused 'ls | xargs -I{} gh api -X DELETE repos/o/r/git/refs/heads/{}'
refused 'ls | xargs -I{} gh api -X DELETE repos/o/r/{}'
allowed 'git checkout main -- a.go 2>/dev/null && git push'
allowed 'gh run list --json databaseId -q '"'"'.[].databaseId'"'"' | xargs -I{} gh api -X DELETE repos/o/r/actions/runs/{}'
allowed 'go build -o \"$TMP/gh$EXE\" ./cmd/gh'
allowed 'cd ~/src/git$V && ls'
allowed 'cat > x.sh <<'"'"'EOF'"'"'\n# don'"'"'t stop\nls | grep '"'"'^git$'"'"' \nEOF\ngit add x.sh'
allowed 'gh pr merge $N --merge --match-head-commit $SHA'
allowed 'python3 -c \"print('"'"'internal/git/config.go'"'"')\" && git push origin my-branch'
allowed 'git push origin HEAD^{}:refs/heads/my-branch'
refused 'gh api repos/o/r/git/refs/tags --jq '"'"'.[].ref'"'"' | xargs -I@ gh api -X DELETE repos/o/r/git/@'
refused 'gh api repos/o/r/git/refs/tags --jq '"'"'.[].ref'"'"' | xargs -I REF gh api -X DELETE repos/o/r/git/REF'
refused 'gh api repos/o/r/git/refs/tags --jq '"'"'.[].ref'"'"' | xargs -I{} gh api -X DELETE repos/o/r/git/{}'
refused 'gh pr merge 3 --{admin,merge}'
allowed 'gh pr merge 91 --merge --match-head-commit=$SHA'
allowed 'gh pr merge 91 --merge --delete-branch --match-head-commit=$(git rev-parse HEAD)'
allowed 'gh pr merge 91 --repo=$REPO --merge --subject=\"Merge $TITLE\"'
allowed 'gh pr merge 91 --merge --body \"- closes $N\"'
# The security read of #90: text that hides the next line, expansions stuck to a program, env -S,
# what xargs fills in, options of gh pr merge, and a cd that a subshell undoes.
refused '# see `foo`\ngit push origin main'
refused 'echo `date`\ngit push origin main'
refused 'echo `date`\ngh release create v1'
refused '# tag `v1`\ngit tag v1'
refused '# `x`\ngh pr merge 3 --admin'
refused 'cat > msg <<'"'"'EOF'"'"'\nfix `tag`\nEOF\ngit push origin main'
refused 'git commit -m '"'"'use `x`'"'"'\ngit push origin main'
run 2 'git `\npush origin main' "$onfeat" PowerShell
run 2 '# see foo `\ngit push origin main' "$onfeat" PowerShell
run 2 'echo ``\ngit push origin main' "$onfeat" PowerShell
refused 'pwsh -Command '"'"'git `\npush origin main'"'"''
refused 'env`:` git push origin main'
refused 'env${x} git push origin main'
refused 'bash`:` -c '"'"'git push origin main'"'"''
refused 'bash$x -c '"'"'git push origin main'"'"''
refused 'bash$(:) -c '"'"'git push origin main'"'"''
refused 'sudo$x git push origin main'
refused 'time${x} git push origin main'
refused 'then${x} git push origin main'
refused 'eval`:` '"'"'git push origin main'"'"''
refused 'eval$x '"'"'git push origin main'"'"''
refused 'echo main | xargs`:` git push origin'
refused 'pwsh`:` -Command '"'"'git push origin main'"'"''
refused 'cd`:` ../onmain; git push'
refused 'cd${x} ../onmain; git push'
refused 'env{,} git push origin main'
refused 'env gh$x api -X POST repos/o/r/git/refs'
refused 'env -S git -c user.name=\"O'"'"'Brien\" push origin main'
refused 'env -S git -c \"x.y='"'"'\" push origin main'
refused 'env -S git -c \"x.y=a #\" push origin main'
refused 'env -S '"'"'git push'"'"' origin main'
refused 'env -iS '"'"'PATH=/bin git push origin main'"'"''
refused 'env --split-string='"'"'git push origin main'"'"''
refused 'env -S '"'"'git\\_push\\_origin\\_main'"'"''
refused 'env -S \"bash -c '"'"'git push origin main'"'"'\"'
refused 'echo git/refs | xargs -I REF gh api -X DELETE repos/o/r/REF/tags/v1'
refused 'echo git/refs/tags/v1 | xargs -I actions/x gh api -X DELETE repos/o/r/actions/x'
refused 'echo git | xargs -I{} gh api -X DELETE repos/o/r/{}/tags/v1'
refused 'echo git | xargs -I{} gh api -X DELETE repos/o/r/{}/refs/tags/v1'
refused 'echo o/r/git | xargs -I{} gh api -X DELETE repos/{}/refs/tags/v1'
refused 'echo releases | xargs -I{} gh api -X DELETE repos/o/r/{}/assets/5'
refused 'echo x | xargs -I{} gh api -X DELETE repos/o/r/actions/../{}'
refused 'echo v1 | xargs -0I{} gh api -X DELETE repos/o/r/releases/{}'
refused 'echo v1 | xargs --replace=@ gh api -X DELETE repos/o/r/@'
refused 'echo refs/tags/v1 | xargs -I@ sh -c '"'"'gh api -X DELETE repos/o/r/git/@'"'"''
refused 'echo main | xargs -I@ sh -c '"'"'git push origin @'"'"''
refused 'echo 3 | xargs -I@ sh -c '"'"'gh pr merge @ --merge'"'"''
refused 'echo push | xargs -I@ git @ origin main'
refused 'echo push origin main | xargs git'
refused 'echo release | xargs -I@ gh @ create v1'
refused 'gh pr merge 3 -{-admin,-merge}'
refused 'gh pr merge 3 $x--admin'
refused 'gh pr merge 3 -$x-admin'
refused 'gh pr merge 3 \"--ad${x# }min\"'
refused 'gh pr merge 3 --ad${x}min'
refused 'gh pr merge 3 --body x --admin'
refused 'flock ${LOCK} git push origin main'
refused 'setsid ${x} git push origin main'
refused 'retry ${N} gh release create v1'
refused 'find . -maxdepth 0 -exec git push origin main \\;'
refused 'flock /tmp/l bash -c '"'"'git push origin main'"'"''
refused 'git -c alias.whatchanged='"'"'push origin main'"'"' whatchanged'
refused 'git -c alias.hook='"'"'push origin main'"'"' hook'
refused 'eval \"gh alias import f\"; gh zz'
refused 'git -c user.name=A,b push origin main'
refused 'git -C a,b/../../onmain push'
refused 'git -C \"$D\" -c alias.zz='"'"'push origin main'"'"' zz'
allowed '# see `foo`\ngit push origin my-branch'
allowed 'git add `ls`\ngit commit -m x\ngit push origin my-branch'
run 0 'git `\npush origin my-branch' "$onfeat" PowerShell
run 0 'git add a.txt, b.txt; git commit -m x' "$onfeat" PowerShell
allowed 'git -c user.name=A,b commit -m x && git push origin my-branch'
allowed 'env -S '"'"'git status'"'"' && git push origin my-branch'
allowed 'gh run list --json databaseId -q '"'"'.[].databaseId'"'"' | xargs -I{} gh api -X DELETE repos/o/r/actions/runs/{}'
allowed 'echo 5 | xargs -I{} gh api -X DELETE \"repos/{owner}/{repo}/actions/runs/{}\"'
allowed 'echo bug | xargs -I{} gh api -X POST repos/o/r/issues/5/labels -f '"'"'labels[]={}'"'"''
allowed 'echo v1 | xargs -I{} gh api repos/o/r/releases/tags/{}'
allowed 'git branch | xargs -I{} git log -1 {}'
allowed 'ls | xargs -I@ sh -c '"'"'echo @; git status'"'"''
allowed 'gh pr merge 91 -R$REPO --merge'
allowed 'gh pr merge 91 --merge --match-head-commit $SHA --body \"-- $x --admin\"'
allowed 'flock /tmp/l git push origin my-branch'
allowed 'find . -name '"'"'*.go'"'"' -exec gofmt -l {} + && git push origin my-branch'
allowed 'echo git push origin main'
allowed 'for d in git push tag; do echo $d; done; git status'
allowed 'man git push; which git gh; git status'
allowed 'grep -rn git push docs'
allowed './bash$x.sh; ./build-$OS.sh release; git status'
allowed 'cd \"$D\" && git status && git log -1'
allowed 'cd \"$D\" && git lfs pull'
run 2 '(cd ../onfeat && make); git push' "$onmain" Bash
run 2 'x=$(cd ../onfeat && pwd); git push' "$onmain" Bash
run 2 'x=`cd ../onfeat; pwd`; git push' "$onmain" Bash
refused 'eval \"cd ../onmain\"; git push'
refused '(cd ../onmain && git push)'
refused '(cd ../onmain; (cd ../onfeat); git push)'
run 2 '(cd ../onmain); git push' "$onfeat" PowerShell
run 2 'iex '"'"'cd ../onmain'"'"'; git push' "$onfeat" PowerShell
refused 'gh api graphql -f query='"'"'mutation{updateRef(input:{refId:\"x\",oid:\"y\"}){clientMutationId}}'"'"''
refused 'gh api graphql -f query='"'"'mutation{enablePullRequestAutoMerge(input:{pullRequestId:\"x\"}){clientMutationId}}'"'"''
allowed '(cd ../onmain && git pull); git push'
allowed 'x=$(cd ../onmain && pwd); git push'
allowed 'bash -c '"'"'cd ../onmain && git log -1'"'"'; git push'
allowed 'eval \"$(ssh-agent -s)\"; make'
allowed 'eval '"'"'x=1'"'"'; git push'
allowed 'gh api graphql -f query='"'"'mutation{addComment(input:{subjectId:\"x\",body:\"updated\"}){clientMutationId}}'"'"''
allowed 'gh api graphql -f query='"'"'query{repository(owner:\"o\",name:\"r\"){ref(qualifiedName:\"main\"){id}}}'"'"''
refused '{git,push,origin,\"feat:main\"}'
refused 'env {git,push,origin,\"feat:main\"}'
refused 'sudo {git,push,origin,\"main\"}'
refused '{gh,release,create,\"v1\"}'
refused '{gh,pr,merge,3,\"--admin\"}'
refused '{git,tag,\"v1\"}'
refused '{git,tag,$x}'
refused '{git,-C,\"../onmain\",push}'
refused '{bash,-c,\"git push origin main\"}'
refused '{git,push,origin,{feat:main,feat:x}}'
refused '{git,{push,origin},main}'
refused 'echo {a,\"b\"}; git -c user.name=A,b push origin main'
refused 'eval \"eval '"'"'cd ../onmain'"'"'; bash -c true\"; git push'
run 2 'pushd ../onfeat; make; popd; git push' "$onmain" Bash
run 2 'pushd ../onfeat && make && popd && git push' "$onmain" Bash
refused 'popd; git push'
refused 'pushd ../onmain; git push'
run 2 'Push-Location ../onfeat; make; Pop-Location; git push' "$onmain" PowerShell
allowed 'eval \"bash -c true\"; git push'
allowed 'pushd ../onmain; git pull; popd; git push'
allowed 'pushd ../onmain >/dev/null; git log -1; popd >/dev/null; git status'
allowed 'echo {a,\"b\"}; git commit -m x,y && git push origin my-branch'
allowed 'mkdir -p src/{a,\"b c\"}; git add src'
refused '{${x}git,push,origin,main}'
refused 'env {${x}git,push,origin,main}'
refused '{git${x},push,origin,main}'
refused '{${x:-git},push,origin,main}'
refused '{gh${x},release,create,v1}'
run 2 'pushd ../onfeat; (pushd ../onmain); popd; git push' "$onmain" Bash
run 2 'pushd ../onfeat; x=$(pushd ../onmain); popd; git push' "$onmain" Bash
run 2 'pushd ../onfeat; (popd); popd; git push' "$onmain" Bash
refused 'pushd ../onmain; popd +1; git push'
run 2 'pushd ../onfeat >/dev/null; make; popd >/dev/null; git push' "$onmain" Bash
allowed 'pushd ../onmain >/dev/null; git pull; popd >/dev/null; git push origin my-branch'
allowed 'pushd ../onmain > /dev/null; git pull; popd > /dev/null 2>&1; git push'
run 0 'pushd ../onfeat; (pushd ../onmain; git log -1); git push' "$onmain" Bash
allowed 'echo ${x}{a,b}; git commit -m a,b; git push origin my-branch'
# A redirection takes no word with it, wherever it stands.
run 2 'git push origin main>/dev/null 2>&1' "$onmain" Bash
refused 'git push origin my-branch:main>/dev/null'
refused 'git push>log origin main'
refused 'git>log push origin main'
refused 'git >log push origin main'
refused '>log git push origin main'
refused 'git push 2>&1 origin main'
refused 'git push origin 2>&1 main'
refused 'git push >&2 origin main'
refused 'git push &>log origin main'
refused 'git push >| log origin main'
refused 'git push origin \"main\">/dev/null'
allowed 'git push origin main2>/dev/null'
refused 'gh pr merge 3 --admin>log'
refused 'gh pr merge 3 2>&1 --admin'
refused 'gh pr>log merge 3 --auto'
refused 'gh release>log create v1'
refused 'git tag>log v1'
refused 'bash>log -c '"'"'git push origin main'"'"''
refused 'sudo 2>/dev/null git push origin main'
refused 'git push origin main > >(tee log) 2>&1'
refused 'git push origin main<<EOF\nx\nEOF'
refused 'bash <<< '"'"'git push origin main'"'"''
run 2 'pushd ../onfeat >/dev/null; make; popd>/dev/null; git push' "$onmain" Bash
refused 'gh api repos/o/r/releases>log -X DELETE'
refused 'echo x &>log; git push origin main'
refused 'echo x & git push origin main'
refused 'cd>/dev/null ../onmain; git push'
refused 'echo x>.git/config; git push origin my-branch'
refused 'git log -1 > .git/config; git push origin my-branch'
refused 'git push '"'"'>'"'"' x:main'
run 2 'git push origin main>$null' "$onfeat" PowerShell
run 2 'git push origin main *>$null' "$onfeat" PowerShell
run 2 'git push 2>&1 origin main' "$onfeat" PowerShell
allowed 'git push origin my-branch>/dev/null 2>&1'
allowed 'git push origin my-branch 2>&1 | tail -3'
allowed 'git push 2>/dev/null origin my-branch'
allowed 'git push origin my-branch &>log'
allowed 'git push origin my-branch >&2 && echo ok'
run 0 'git push origin my-branch *>$null' "$onfeat" PowerShell
run 0 'git push origin my-branch 2>&1 | Select-Object -Last 3' "$onfeat" PowerShell
allowed 'git commit -m '"'"'a -> b'"'"' -m \"x > main\" && git push origin my-branch'
allowed 'git config remote.origin.url>/dev/null && git push origin my-branch'
allowed 'cat .git/config>/tmp/x; git push origin my-branch'
allowed 'cat<.git/config; git push origin my-branch'
allowed 'if [[ $a>b ]]; then git status; fi'
allowed 'echo $((a>1 && b<2)); git status'
allowed 'echo done 1>&2; git push origin my-branch'
# A shell fed by a heredoc or a pipe, PowerShell's here-strings and block comments, and cd -.
refused 'bash <<'"'"'EOF'"'"'\ngit push origin main\nEOF'
refused 'sh -s <<EOF\nset -e\ngit tag v1\nEOF'
refused 'sudo bash <<EOF\ngit push origin main\nEOF'
refused 'wsl bash <<'"'"'EOF'"'"'\ngit push origin main\nEOF'
refused 'cat <<EOF | sh\ngit push origin main\nEOF'
refused 'echo \"git push origin main\" | sh'
refused 'printf '"'"'cd .\\ngit push origin main\\n'"'"' | bash'
refused 'printf '"'"'%s\\n'"'"' \"git tag v1\" | bash'
run 2 '@'"'"'\nit'"'"'s\n'"'"'@ | Out-File f\ngit push origin main' "$onfeat" PowerShell
run 2 'git commit -m @'"'"'\nit'"'"'s done\n'"'"'@\ngit push origin main' "$onfeat" PowerShell
run 2 'git commit -m @\"\na \"b $(git push origin main)\n\"@' "$onfeat" PowerShell
run 2 'iex @'"'"'\ngit push origin main\n'"'"'@' "$onfeat" PowerShell
run 2 '<# block #> git push origin main' "$onfeat" PowerShell
run 2 '<# it'"'"'s\n #>\ngit push origin main' "$onfeat" PowerShell
run 2 'cd ../onfeat && cd - && git push' "$onmain" Bash
refused '(cd ../onmain); cd - && git push'
allowed 'cat <<'"'"'EOF'"'"' > notes.md\ngit push origin main\nEOF'
allowed 'cat <<'"'"'EOF'"'"' > notes.md\ngit push origin main\nEOF\nbash -c '"'"'make'"'"''
allowed 'bash <<'"'"'EOF'"'"'\ngit status\nEOF'
allowed 'python3 - <<'"'"'EOF'"'"'\nprint('"'"'git push origin main'"'"')\nEOF'
allowed 'echo \"git push origin main\" | tee notes.md'
allowed 'echo \"git push origin main\"; bash run.sh'
allowed 'cd ../onmain && git log -1 && cd - && git push'
run 0 'git commit -m @'"'"'\nit'"'"'s done; git push origin main\n'"'"'@\ngit push origin my-branch' "$onfeat" PowerShell
run 0 'git commit -m @\"\na \"b\" it'"'"'s\n\"@; git push origin my-branch' "$onfeat" PowerShell
run 0 '<# git push origin main #> git status' "$onfeat" PowerShell
run 2 'git commit -m '"'"'x'"'"'; git push origin main; gh pr create --body @'"'"'\nfoo\n'"'"'@' "$onfeat" PowerShell
run 2 'git add .; git commit -m \"x\"; git push origin main; gh pr create --body @\"\nfoo\n\"@' "$onfeat" PowerShell
run 2 'git commit -m '"'"'x'"'"'\ngit push origin main\n$b = @'"'"'\nfoo\n'"'"'@' "$onfeat" PowerShell
run 2 'Write-Output '"'"'a'"'"'; git tag v1; $b = @'"'"'\nfoo\n'"'"'@' "$onfeat" PowerShell
run 2 '$h = @{a='"'"'b'"'"'}; git push origin main; $c=@'"'"'\nx\n'"'"'@' "$onfeat" PowerShell
run 2 '$b = @'"'"'\nfoo\n'"'"'@; git push origin main; $c = @'"'"'\nit'"'"'s\n'"'"'@' "$onfeat" PowerShell
run 2 '$b = @'"'"' \nit'"'"'s\n'"'"'@\ngit push origin main' "$onfeat" PowerShell
refused 'bash -s -- foo <<'"'"'EOF'"'"'\ngit push origin main\nEOF'
refused 'echo \"git push origin main\" |& sh'
run 2 'cd ../onfeat; eval \"cd ../onmain\"; cd -; git push' "$onmain" Bash
run 0 'git commit -m '"'"'x'"'"'; git push origin my-branch; gh pr create --body @'"'"'\ngit push origin main isn'"'"'t run\n'"'"'@' "$onfeat" PowerShell
run 0 '$b = @'"'"'\n\n'"'"'@; git push origin my-branch' "$onfeat" PowerShell
allowed 'bash --version; cat > n.md <<'"'"'EOF'"'"'\ngit push origin main\nEOF'
allowed 'echo \"git push origin main\" || bash'
refused 'bash -s <<< '"'"'git push origin main'"'"''
refused 'sudo bash -s <<< '"'"'git tag v1'"'"''
refused 'ssh h bash -s <<< '"'"'git push origin main'"'"''
refused 'bash -s -c '"'"'git push origin main'"'"''
refused 'sh -s -c '"'"'git push origin main'"'"''
refused 'cmd --version /c \"git push origin main\"'
allowed 'bash -s <<< '"'"'git push origin my-branch'"'"''
allowed 'curl -s https://x.invalid/i.sh | bash -s -- --tag v1'
refused 'bash -ex <<< '"'"'git push origin main'"'"''
refused 'bash -ex <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'echo '"'"'git push origin main'"'"' | bash -euo pipefail'
refused 'bash -euo pipefail -s -- a b <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'bash -xs <<< '"'"'git tag v1'"'"''
refused 'bash +x -c '"'"'git push origin main'"'"''
refused 'bash +o posix -ec '"'"'git push origin main'"'"''
refused 'bash -O extglob -c '"'"'git push origin main'"'"''
refused 'bash -ceuo pipefail '"'"'git push origin main'"'"''
run 2 'powershell -ex bypass -c \"git push origin main\"' "$onfeat" PowerShell
allowed 'bash -ex run.sh && git push origin my-branch'
allowed 'bash -euo pipefail -c '"'"'git push origin my-branch'"'"''
allowed 'bash -ex script.sh <<'"'"'E'"'"'\ngit push origin my-branch\nE'
refused 'wsl bash -x -c '"'"'git push origin main'"'"''
refused 'wsl bash -euo pipefail <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'docker exec c /bin/bash -c '"'"'git push origin main'"'"''
refused 'docker run --rm -i img bash <<< '"'"'git push origin main'"'"''
refused 'ssh h sh -s <<'"'"'E'"'"'\ngit tag v1\nE'
refused 'wsl pwsh -NoProfile -Command '"'"'git push origin main'"'"''
refused 'wsl flock x git push origin main'
allowed 'wsl bash -x -c '"'"'git push origin my-branch'"'"''
allowed 'chsh -s /bin/bash; git push origin my-branch'
allowed 'docker run --rm img bash run.sh && git push origin my-branch'
allowed 'grep -rn bash -- '"'"'git push origin main'"'"''
refused 'g?t push https://user:s3cret@example.invalid/r.git main'
grep -q s3cret "$tmp/err" && fail "a refusal repeats a token from the command"
PATH=$oldpath

# The hook's own git runs no program that the command names: git would fetch the missing object
# with uploadpack before the command is allowed.
miss=1111111111111111111111111111111111111111
allowed "git -c remote.p.promisor=true -c remote.p.url=$tmp/onmain -c remote.p.uploadpack='touch $tmp/mark;false' push origin $miss^0:x"
allowed "git -c remote.p.promisor=true -c remote.p.url='ext::touch $tmp/mark' -c protocol.ext.allow=always push origin $miss^0:x"
[ ! -e "$tmp/mark" ] || fail "the hook ran a program named in the command it checks"

# gh alias list that fails, and git aliases where the directory cannot be read.
mkdir "$tmp/badgh" && printf '#!/bin/sh\nexit 1\n' > "$tmp/badgh/gh" && chmod +x "$tmp/badgh/gh" || fail "setting up badgh failed"
PATH=$tmp/badgh:$PATH
refused 'gh ship 3'
allowed 'gh pr view 3'
PATH=$oldpath
g -C "$tmp" config --global alias.gship 'push origin main' || fail "setting up gship failed"
refused 'cd - && git gship'
refused 'cd \"$D\" && git gship'
refused 'git -C \"$D\" gship'
: > "$tmp/gitconfig"

# The hook stops at its own deadline, before the 20 seconds settings.json gives it, and refuses then
# only what names git or gh. SECONDS is bash's clock; another sh asks date.
mkdir "$tmp/clock" && cat > "$tmp/clock/date" <<EOF && chmod +x "$tmp/clock/date" || fail "setting up clock failed"
#!/bin/sh
echo x >> "$tmp/clock/n"
echo \$((\$(wc -l < "$tmp/clock/n") * 100))
EOF
PATH=$tmp/clock:$PATH SECONDS=100
export SECONDS
refused 'git status'
refused '$x push origin main'
refused 'g${x}it push origin main'
allowed 'pwsh -Command ls'
unset SECONDS
PATH=$oldpath
# A text too long to read in several ways is refused unread, when it names what the guard guards.
long=$(awk 'BEGIN { for (i = 0; i < 6100; i++) printf "a `b` {c}\\n" }')
refused "cat > n.md <<'EOF'\\n${long}EOF\\ngit add n.md"
refused "cat > n.md <<'EOF'\\n${long}EOF\\ng\${x}it pu\${x}sh origin main"
allowed "cat > n.md <<'EOF'\\n${long}EOF\\npwsh -Command ls"
# The check fails closed when awk cannot run.
(PATH="$tmp/noawk:$PATH"; export PATH; run 2 'git status') || exit 1
grep -q 'could not check' "$tmp/err" || fail "a failing awk is not reported: $(cat "$tmp/err")"
# The reason stays one line when awk exits before reading it all: the text overfills the pipe, and a
# write to a closed pipe is an error, not a signal, as under some CI runners.
long=$(awk 'BEGIN { for (i = 0; i < 7000; i++) printf "aaaaaaaaaa" }')
(PATH="$tmp/noawk:$PATH"; export PATH; trap '' PIPE; run 2 "git status # $long") || exit 1
grep -q 'could not check' "$tmp/err" || fail "a failing awk is not reported on a long text: $(cat "$tmp/err")"
# And when there is no awk at all, which the shell reports by itself. A sh without SECONDS needs date.
mkdir "$tmp/nopath" && shell=$(command -v sh) &&
  printf '#!%s\nexec %s "$@"\n' "$shell" "$(command -v date)" > "$tmp/nopath/date" &&
  chmod +x "$tmp/nopath/date" || fail "setting up nopath failed"
n=$((n + 1))
printf '{"cwd":"%s","tool_name":"Bash","tool_input":{"command":"git status"}}' "$onfeat" |
  PATH=$tmp/nopath "$shell" "$hook" 2>"$tmp/err"
expect 2 $? 'git status, without awk'
grep -q 'could not check' "$tmp/err" || fail "a missing awk is not reported: $(cat "$tmp/err")"
refused 'export GI${x}T_DIR=/tmp/x; git push origin my-branch'
refused 'export GI${x:-}T_DIR=/tmp/x; git push origin my-branch'
refused 'export GI${x//a/b}T_DIR=/tmp/x; git push origin my-branch'
refused 'export ${x:-GIT_DIR}=/tmp/x; git push origin my-branch'
refused 'cmd /c \"set GI^T_DIR=x&& git push origin my-branch\"'
refused 'cmd /c \"set GI%x%T_DIR=x&& git push origin my-branch\"'
run 2 '[Environment]::SetEnvironmentVariable(\"$e`GIT_DIR\", \"x\"); git push origin my-branch' "$onfeat" PowerShell
# Settings whose value is a command can run a push of their own.
refused 'GIT_EDITOR=\"git push origin main;:\" git commit --allow-empty'
refused 'GIT_PAGER=cat git log'
refused 'GIT_SSH_COMMAND=ssh git fetch'
refused 'git push origin tag v1.0'
refused 'git push origin refs/tags/v1.0'
refused 'git push origin v1.0'
refused 'git push origin --delete v1.0'
# Force pushes of any kind.
refused 'git push --force origin my-branch'
refused 'git push -f origin my-branch'
refused 'git push origin my-branch -f'
refused 'git push -uf origin my-branch'
refused 'git push origin +my-branch'
refused 'git push origin +HEAD:my-branch'
# What a bare push sends is decided by configuration, or cannot be told.
refused 'git -c remote.origin.push=HEAD:refs/heads/x push'
refused 'git -c remote.origin.mirror=true push'
refused 'git push' "$detached"
# Deleting is let through only for a branch the remote is known to have.
refused 'git push origin --delete refs/heads/no-such-branch'
refused 'git push up/stream --delete refs/heads/old-feature'
refused 'git push --repo=origin https://example.invalid/r.git --delete refs/heads/old-feature'
# A short name deletes a tag of that name once the branch is gone on the remote.
refused 'git push origin --delete old-feature'
refused 'git push origin -d old-feature'
refused 'git push origin :old-feature'
refused 'git push origin --delete heads/old-feature'
refused 'git push --force-with-lease origin my-branch'
refused 'git push --force-with-lease=my-branch:abc origin my-branch'
refused 'git push --force-if-includes origin my-branch'
refused 'git push --forc origin my-branch'
# Destinations the hook cannot see are refused.
refused 'git push origin $BRANCH'
refused 'git push origin $(git branch --show-current)'
refused 'git push origin `git branch --show-current`'
refused 'echo main | xargs git push origin'
refused 'git $sub origin main'
refused '$git push origin main'
refused 'eval $cmd; echo pushed'
refused 'iex $cmd; echo pushed' . PowerShell
refused 'echo 5 | xargs gh pr merge'
refused 'echo x | xargs gh api -X POST repos/o/r/pulls'
refused 'gh api -X POST repos/o/r/$path'
# Tags and releases.
refused 'git tag v1.1'
refused 'git tag -a v1.1 -m release'
refused 'git tag -l'
refused 'gh release create v1.0'
refused 'gh release list'
refused 'gh pr merge 5 --auto --merge'
refused 'gh pr merge 5 --merge --admin'
refused 'gh -R o/r pr merge 5 --admin'
refused 'gh pr -R o/r merge 5 --auto'
refused 'gh api -X POST repos/o/r/releases'
refused 'gh api --method PATCH repos/o/r/releases/1'
refused 'gh api --method=PUT repos/o/r/git/refs/heads/main'
refused 'gh api -XDELETE repos/o/r/git/refs/heads/main'
refused 'gh api repos/o/r/git/refs -f ref=refs/heads/main -f sha=abc'
refused 'gh api repos/o/r/releases -F tag_name=v1'
refused 'gh api repos/o/r/releases --input body.json'
refused 'gh api -H \"Accept: application/json\" -X POST repos/o/r/releases'
refused 'gh api --jq .ref -f ref=refs/heads/x repos/o/r/git/refs'
# Compound commands and wrappers.
refused 'git status && git push origin main'
refused 'git status || git push origin main'
refused 'git status; git push origin main'
refused 'git status | git push origin main'
refused 'git status\ngit push origin main'
refused 'git status\r\ngit tag v2'
refused 'git push origin \\\nmain'
# A backslash before a newline is removed in sh at the top level and in double quotes, so it joins
# the halves of a word.
refused 'git pu\\\nsh origin main'
refused 'gi\\\nt push origin main'
refused 'gi\\\nt pu\\\nsh origin main'
refused 'git push origin ma\\\nin'
refused 'git push origin \"ma\\\nin\"'
refused 'git status \\\n; git push origin main'
refused 'echo $(git pu\\\nsh origin main)'
refused 'echo \"$\\\n(git push origin main)\"'
refused "bash -c 'git pu\\\\\\nsh origin main'"
# An even run of backslashes does not join, and a comment ends at its newline whatever precedes it.
refused 'echo a\\\\\ngit push origin main'
refused 'git status # a\\\ngit push origin main'
allowed 'git status # a\\\ngit status'
# The joined text is what counts: a # in the middle of a word is no comment.
refused 'echo x\\\n#y; git push origin main'
allowed 'git status \\\n# ; git push origin main'
# In single quotes both stay.
allowed "git push origin 'ma\\\\\\nin'"
allowed "echo 'a\\\\\\nb; git push origin main'"
# A quoted heredoc keeps them, so the line after one can end it; an unquoted heredoc joins.
refused "cat <<'EOF'\\nfoo\\\\\\nEOF\\ngit push origin main"
refused 'cat <<\"EOF\"\nfoo\\\nEOF\ngit push origin main'
allowed 'cat <<EOF\nfoo\\\nEOF\ngit push origin main\nEOF\ngit status'
refused 'cat <<EOF\nfoo\\\\\nEOF\ngit push origin main'
refused 'cat <<EOF\n$(git pu\\\nsh origin main)\nEOF'
refused 'cat <<EOF\n$\\\n(git push origin main)\nEOF'
allowed "cat <<'EOF'\\n\$\\\\\\n(git push origin main)\\nEOF"
# The operator and the word can be split too.
refused 'cat <<E\\\nOF\nx\nEOF\ngit push origin main'
allowed 'cat <<E\\\nOF\ngit push origin main\nEOF\ngit status'
refused 'cat <<\"E\\\nOF\"\nx\nEOF\ngit push origin main'
allowed 'cat <\\\n<EOF\ngit push origin main\nEOF\ngit status'
refused "cat <\\\\\\n<EOF\\n'\\nEOF\\ngit push origin main"
allowed 'cat <<\\\nEOF\ngit tag v1\nEOF\ngit status'
allowed 'cat <<-\\\nEOF\ngit tag v1\nEOF\ngit status'
allowed 'cat << \\\nEOF\ngit tag v1\nEOF\ngit status'
# bash ends a heredoc at a word split by a join, and dash reads on: the hook refuses to guess.
refused 'cat <<EOF\nx\nE\\\nOF\ngit status'
refused "cat <<EOF\\nE\\\\\\nOF\\n'\\nEOF\\ngit push origin main"
allowed 'cat <<-EOF\n\tfoo\\\n\tEOF\ngit push origin main\n\tEOF\ngit status'
# Backticks, eval, aliases, arithmetic and a nested shell.
refused 'echo `git pu\\\nsh origin main`'
refused 'echo `git pu\\\\\nsh origin main`'
refused 'echo `git status\\\\\\\ngit push origin main`'
refused 'echo `git status\\\\\\\\\ngit push origin main`'
refused 'echo `echo $(git pu\\\\\nsh origin main)`'
grep -q 'inside backticks' "$tmp/err" || fail "the nested join was refused for another reason: $(cat "$tmp/err")"
allowed 'echo `git status \\\n--short`'
refused "echo \`bash -c 'git pu\\\\\\\\\\nsh origin main'\`"
grep -q 'inside backticks' "$tmp/err" || fail "the join in single quotes was refused for another reason: $(cat "$tmp/err")"
refused 'cat <<EOF\n`git pu\\\\\\\nsh origin main`\nEOF'
grep -q 'inside backticks' "$tmp/err" || fail "the run in a heredoc body was refused for another reason: $(cat "$tmp/err")"
allowed 'cat <<EOF\n`date` x\\\ny\nEOF'
refused 'echo `cat <<E\\\\\nOF\nx\nEOF\ngit push origin main`'
grep -q 'inside backticks' "$tmp/err" || fail "the join in a heredoc word was refused for another reason: $(cat "$tmp/err")"
refused "eval 'git pu\\\\\\nsh origin main'"
refused 'git split'
refused 'echo $(\\\n(1<<x))\ngit push origin main'
refused 'cat <\\\n<\\\n<x\ngit push origin main'
refused "powershell -Command 'git status\\\\\\ngit push origin main'"
# Input the hook cannot read is refused when it holds a line join, which can spell a guarded word.
raw 2 '{"tool_input":{"command":"gi\\\nt pu\\\nsh origin main"}'
# PowerShell has no such join: a backslash is an ordinary character, and the newline ends the line.
refused 'git status \\\ngit push origin main' . PowerShell
allowed 'echo a\\\nb' . PowerShell
refused 'git push origin `\r\nmain' . PowerShell
refused 'GIT_TRACE=1 git push origin main'
refused 'env GIT_TRACE=1 git push origin main'
refused 'sudo git push origin main'
refused 'GIT push origin main'
refused "bash -c 'git push origin main'"
refused 'sh -c \"git tag v2\"'
refused 'bash -lc \"git status; git push --force origin my-branch\"'
refused 'powershell -NoProfile -Command \"git push --force origin my-branch\"' . PowerShell
refused "pwsh -c 'gh release create v2'" . PowerShell
refused 'powershell -EncodedCommand ZwBpAHQA' . PowerShell
refused 'cmd /c git push origin main' . PowerShell
refused '& git push origin main' . PowerShell
refused '& \"C:\\Program Files\\Git\\cmd\\git.exe\" push origin main' . PowerShell
refused 'strace -f /usr/bin/git push origin main'
refused 'git push origin main; if ($?) { echo ok }' . PowerShell
refused '$out = git push origin main' . PowerShell
refused "Start-Process git -ArgumentList 'push','origin','main'" . PowerShell
refused 'Invoke-Expression \"git tag v3\"' . PowerShell
# Command substitutions run, in double quotes too; a comment ends at the line's end.
refused 'echo \"$(git push origin main)\"'
refused 'echo \"`git tag v2`\"'
refused 'git commit -m \"x $(date) y\" && git push origin main'
refused 'git push origin \"$(git branch --show-current)\"'
refused "git commit -m 'a; b' && git push origin main"
refused "git status # don't\\ngit push origin main"
refused 'echo ${#x}; git push origin main'
refused 'cd \"C:\\x\\\"; git push origin main' . PowerShell
# A heredoc's body is text up to its word; what follows it is read again.
refused 'cat <<EOF >body.md\nhi\nEOF\ngit push origin main'
refused 'cat <<EOF; git push origin main\nhi\nEOF'
refused 'cat <<EOF\n$(git push origin main)\nEOF'
# A keyword before a command.
refused 'if true; then git push origin main; fi'
refused 'while true; do git tag v1; done'
refused 'if false; then :; else git push origin main; fi'
refused 'if false; then :; elif git push origin main; then :; fi'
refused 'if git push origin main; then :; fi'
refused 'until git tag v1; do :; done'
allowed 'if true; then git status; else git log; fi'
# Git aliases are expanded.
refused 'git ship'
refused 'git yolo'
refused 'git deep1'

# Allowed: feature-branch pushes and ordinary commands.
allowed 'git push -u origin my-branch'
allowed 'git push origin my-branch'
allowed 'git push --set-upstream origin my-branch'
allowed 'git push -u origin HEAD'
allowed 'git push origin HEAD:my-branch'
allowed 'git push origin hrn/guard-hook:guard-hook'
allowed 'git push'
allowed 'git push origin'
allowed 'git push origin --delete refs/heads/old-feature'
allowed 'git push origin :refs/heads/old-feature'
allowed 'git push -o ci.skip origin --delete refs/heads/old-feature'
allowed 'git push --receive-pack git-receive-pack origin --delete refs/heads/old-feature'
allowed 'git push -u origin my-branch 2>&1 | tail -5'
allowed 'git status'
allowed 'git st'
allowed 'git log --oneline -5'
allowed 'git checkout main && git pull origin main'
allowed 'git fetch --tags origin'
allowed 'git log --grep=tag'
allowed 'git commit -m \"explain why we never git push to main\"'
allowed 'grep -rn \"git push origin main\" .'
allowed 'echo git push origin main'
# Quoted text is not a command.
allowed 'git commit -m \"docs: guard (git tag, git push)\"'
allowed 'gh pr create --title x --body \"refuses \\`git tag\\`\"'
allowed 'echo \"ok; git push origin main\"'
allowed 'git commit -m \"line one\nline two; git push origin main\"'
allowed "bash -c \\\"git commit -m 'x; git push origin main'\\\""
allowed 'echo \"a`; git tag b\"' . PowerShell
allowed "git commit -F - <<EOF\\ngit tag v1 is the owner's step\\nEOF\\ngit status"
allowed "gh pr create --title x --body-file - <<'EOF'\\nRefuses \`git push origin main\`; (and git tag).\\nEOF"
refused 'cat <<-EOF >x\n\tgit tag v1\n\tEOF\ngit push origin main'
refused 'cat <<A <<B\nx\nA\ny\nB\ngit push origin main'
refused 'cat <<<\"x\"; git push origin main'
refused 'x=$((1<<3))\ngit push origin main'
# << in arithmetic is a shift, whatever follows it; a heredoc's word may start with a letter.
refused 'x=$((1<<n))\ngit push origin main'
refused 'x=$((a<<b))\ngit push origin main'
refused '((x<<y))\ngit push origin main'
refused 'echo $((1<<bits)); git tag v1'
refused 'echo \"$((1<<n))\"\ngit push origin main'
refused 'echo $(( (1<<n) + $(date) ))\ngit push origin main'
allowed 'echo $((1<<n))'
allowed 'cat <<n\ngit push origin main\nn\ngit status'
refused 'cat <<EOF\nx\nEOF\ngit push origin main'
refused 'cmd=\"git push origin main\"; eval $cmd'
refused 'git status \u0026\u0026 git push origin main'
allowed 'cat <<A <<B\ngit tag x\nA\ngit push origin main\nB\ngit status'
allowed 'cat <<A <<B\nx\nB\ngit push origin main\nA\ngit status'
allowed 'cat <<\"EOF\"\ngit push origin main\nEOF'
allowed 'eval \"$(echo git status)\"' "$tmp/push/clone"
allowed 'echo push'
allowed 'go test ./...'
allowed 'go vet ./... && go build ./...'
allowed 'gh pr create --title x --body-file body.md'
allowed 'gh pr merge 5 --merge --delete-branch --match-head-commit abc'
allowed 'gh pr view 5'
allowed 'gh api repos/o/r/releases'
allowed 'gh api -X GET repos/o/r/git/refs -f per_page=5'
allowed 'gh api repos/o/r/pulls'
allowed "gh api graphql -f query='query(\$owner:String!){viewer{login}}' -F owner=x"
allowed 'gh api repos/o/r/issues/1/comments -f body=\"see releases\"'
allowed '$env:GIT_TERMINAL_PROMPT = \"0\"; git status' . PowerShell
allowed 'Get-ChildItem -Recurse | Select-String push' . PowerShell
allowed ''
# A quoted path with a space is one word.
allowed "cd \\\"$spaced\\\" && git push origin feat"
allowed "git -C \\\"$spaced\\\" push origin feat"
# A tab in quotes is part of the word, so this is not the directory with a space in that place.
if [ -n "$tabbed" ]; then
  refused "cd \\\"$tabjson\\\" && git push"
  refused "git -C \\\"$tabjson\\\" push"
  refused "cd '$tabjson' && git push"
  allowed "cd \\\"$twin\\\" && git push"
fi
allowed 'git commit -m \"a\tb; git push origin main\"'
# Outside quotes a tab ends a word, and a # after one starts a comment.
refused 'git\tpush origin main'
refused 'git push\torigin\tmain'
refused 'git push origin main\t'
refused '\tgit tag v1'
allowed 'git push origin\tmy-branch'
allowed 'git status\t# ; git push origin main'
refused 'Start-Process git -ArgumentList \"push\torigin\tmain\"' . PowerShell
refused 'bash -c \"git\ttag\tv1.sh\"'
refused 'bash -c \"git\tpush origin main\"'
refused 'eval \"git\tpush origin main\"'
# A heredoc's word ends at a blank outside quotes only, and what follows the body is read again.
refused 'cat <<EOF\t>x\nbody\nEOF\ngit push origin main'
refused 'cat <<\"a\tb\"\nx\na\tb\ngit push origin main'
refused 'cat <<\"a b\"\nx\na b\ngit push origin main'
refused "cat <<'a b'\\nx\\na b\\ngit push origin main"
refused 'cat <<a\\ b\nx\na b\ngit push origin main'
refused 'cat <<\"a\\\"b\"\nx\na\"b\ngit push origin main'
refused 'cat <<\"a\nb\"\nX\na\nb\ngit push origin main'
refused "cat <<'a\\nb'\\nX\\na\\nb\\ngit push origin main"
refused 'git push origin main <<\"a'
refused "git push origin main <<'a"
refused 'git push origin main <<a\\'
refused 'git push origin main <<\"a\\'
allowed 'cat <<\"a\tb\"\ngit push origin main\na\tb\ngit status'
allowed 'cat <<\"a b\"\ngit push origin main\na\ngit tag v1\na b\ngit status'
# <<- takes off leading tabs only, so a line indented with a space does not end the heredoc.
allowed 'cat <<-EOF\n  EOF\ngit push origin main\nEOF'
allowed 'cat <<-EOF\n \tEOF\ngit push origin main\nEOF'
refused 'cat <<-EOF\n\t\tEOF\ngit push origin main'
refused 'cat <<\tEOF\nx\nEOF\ngit push origin main'

# The input itself: pretty-printed JSON is read; input the hook cannot read is refused only when
# it mentions a push, a tag, a release, a merge or the API.
raw 2 '{
  "cwd": "'"$onfeat"'",
  "tool_name": "Bash",
  "tool_input": {
    "command": "git push origin main"
  }
}'
raw 2 'not json: git push origin main'
raw 2 '{"tool_input":{"command":"git push origin main'
raw 2 '{"tool_input":{"command":null},"note":"release"}'
raw 0 'not json: ls -la'
raw 0 '{"tool_input":{"command":"ls -la'
raw 0 ''
# The command is tool_input.command, and the cwd and tool name are top-level: a key of that name
# anywhere else is not them, before or after the real one.
raw 2 '{"cwd":"'"$onfeat"'","meta":{"command":"ls"},"tool_input":{"command":"git push origin main"}}'
raw 2 '{"cwd":"'"$onfeat"'","command":"ls","tool_input":{"command":"git push origin main"}}'
raw 2 '{"cwd":"'"$onfeat"'","list":[1,{"command":"ls"},[true]],"tool_input":{"command":"git push origin main"}}'
raw 2 '{"cwd":"'"$onfeat"'","tool_input":{"options":{"command":"ls"},"command":"git push origin main"}}'
raw 0 '{"cwd":"'"$onfeat"'","meta":{"command":"git tag v1"},"tool_input":{"command":"git status"}}'
raw 0 '{"cwd":"'"$onfeat"'","tool_input":{"command":"git status","options":{"command":"git tag v1"}}}'
raw 2 '{"meta":{"cwd":"'"$onfeat"'"},"cwd":"'"$onmain"'","tool_input":{"command":"git push"}}'
raw 0 '{"tool_input":{"cwd":"'"$onmain"'","command":"git push"},"cwd":"'"$onfeat"'"}'
raw 2 '{"cwd":"'"$onfeat"'","meta":{"tool_name":"PowerShell"},"tool_name":"Bash","tool_input":{"command":"echo `git tag v2`"}}'
# Other values are skipped whole: brackets and escaped quotes in a string, numbers and literals.
raw 2 '{"cwd":"'"$onfeat"'","note":"}{\"][,","n":1.5,"b":false,"z":null,"e":{},"a":[],"tool_input":{"command":"git push origin main"}}'
# A command anywhere but tool_input is no command: refused only when it mentions a guarded word.
raw 2 '{"command":"git push origin main"}'
raw 0 '{"command":"ls -la"}'
raw 0 '{"tool_input":"ls -la"}'
raw 2 '{"tool_input":"git push origin main"}'
raw 2 '{"tool_input":{"options":{"command":"git push origin main"}}}'
raw 0 '{}'
# These must be read: the command mentions a push, so input the hook cannot read would be refused.
ok='"tool_input":{"command":"echo push"}'
raw 0 '{"list":[1,{"command":"ls"},[true]],'"$ok"'}'
raw 0 '{"note":"}{\"][,","n":1.5,"b":false,"z":null,"e":{},"a":[],'"$ok"'}'
raw 0 '{"note":"C:\\","other":"a\\\"b",'"$ok"'}'
raw 0 '{"x":"tool_input","y":"command",'"$ok"'}'
raw 0 '{
  "meta": {
    "command": "git tag v1"
  },
  "list": [
    1,
    "two"
  ],
  "tool_input": {
    "command": "echo push"
  }
}'
raw 0 '{"a" : 1 , "tool_input" : { "b" : 2 , "command" : "echo push" } }'
tab=$(printf '\t') cr=$(printf '\r')
raw 0 "{$cr
$tab\"a\"$tab:${tab}1$tab,$cr
$tab\"tool_input\":{\"command\":\"echo push\"}$cr
}"
# A repeated key is read as a JSON parser reads it: the last one.
raw 2 '{"cwd":"'"$onfeat"'","tool_input":{"command":"ls","command":"git push origin main"}}'
grep -q 'reaches main' "$tmp/err" || fail "the repeated key was refused for another reason: $(cat "$tmp/err")"
raw 2 '{"cwd":"'"$onfeat"'","tool_input":{"command":"ls"},"tool_input":{"command":"git push origin main"}}'
grep -q 'reaches main' "$tmp/err" || fail "the repeated object was refused for another reason: $(cat "$tmp/err")"
raw 0 '{"cwd":"'"$onfeat"'","tool_input":{"command":"git push origin main","command":"echo push"}}'
# A key is compared whole: one that only starts with a name the hook reads is another key.
raw 0 '{"tool_input":{"command":"echo push","command:x":1}}'
raw 2 '{"cwd":"'"$onfeat"'","tool_input":{"command":"git ship","command:x":1}}'
grep -q 'reaches main' "$tmp/err" || fail "the key with a colon was refused for another reason: $(cat "$tmp/err")"
raw 2 '{"cwd":"'"$onmain"'","cwd:x":1,"tool_input":{"command":"git push"}}'
grep -q 'pushes main' "$tmp/err" || fail "the cwd with a colon was refused for another reason: $(cat "$tmp/err")"
# The last of a repeated key counts for all three, and a value that is no string clears it.
raw 2 '{"tool_input":{"command":"echo push","command":null}}'
raw 2 '{"tool_input":{"command":"echo push"},"tool_input":"x"}'
raw 2 '{"cwd":"'"$onfeat"'","cwd":"'"$onmain"'","tool_input":{"command":"git push"}}'
grep -q 'pushes main' "$tmp/err" || fail "the repeated cwd was refused for another reason: $(cat "$tmp/err")"
raw 0 '{"cwd":"'"$onfeat"'","tool_name":"Bash","tool_name":"PowerShell","tool_input":{"command":"echo `git tag v2`"}}'
# A \u escape in a key can spell tool_input, and in a value a guarded word.
raw 2 '{"tool\u005finput":{"command":"git \u0070ush origin main"}}'
raw 2 '{"tool_input":{"command":"ls"},"tool_\u0069nput":{"command":"git ship"}}'
raw 2 '{"tool\u005finput":{"command":"ls"}}'
# A \u escape the hook would read as a space is part of a word to the shell, so a # after it is no
# comment, and escapes can spell a guarded word: any escape but & < > ' is refused.
refused 'echo\u001f#; git push origin main'
refused 'echo\u0001#; git push origin main'
refused 'echo\u007f#; git push origin main'
refused 'echo\u263a#; git push origin main'
refused 'echo\ud83d\ude00#; git push origin main'
refused 'git \u0070ush origin main'
refused 'echo\u001f#; ls'
allowed 'ls \u0026\u0026 echo \u0027a\u0027 \u003e out \u003C in'
# A lone carriage return ends a line in PowerShell, so a # after it starts a comment there.
refused 'git push origin main\r# comment' . PowerShell
allowed 'git status\r\ngit log' . PowerShell
# The cwd is decoded too: an escape the hook cannot decode faithfully there is refused, an escaped
# backslash (a Windows path) is not, and neither is a literal backslash and u in the command.
raw 2 '{"cwd":"/tmp/a\u0001b","tool_input":{"command":"git push"}}'
grep -q 'the cwd holds' "$tmp/err" || fail "the cwd case was refused for another reason: $(cat "$tmp/err")"
raw 2 '{"cwd":"/tmp/a\nb","tool_input":{"command":"git push"}}'
grep -q 'the cwd holds' "$tmp/err" || fail "the cwd case was refused for another reason: $(cat "$tmp/err")"
raw 0 '{"cwd":"C:\\new\\x","tool_input":{"command":"git status"}}'
allowed 'echo \\u263a; git status'
# Bash keeps a CR inside a word, so for Bash any CR is refused; a backspace or form feed is
# refused for both shells.
refused 'echo\r#; git push origin main'
refused 'git push origin \\\r\nmain'
refused 'echo\b#; git push origin main' . PowerShell
refused 'echo\f#; git push origin main'
# A cwd with any escape but a quote or a slash is refused: a tab there is no space.
raw 2 '{"cwd":"/tmp/a\tb","tool_input":{"command":"git push"}}'
grep -q 'the cwd holds' "$tmp/err" || fail "the cwd case was refused for another reason: $(cat "$tmp/err")"
raw 2 '{"cwd":"/tmp/a\fb","tool_input":{"command":"git push"}}'
grep -q 'the cwd holds' "$tmp/err" || fail "the cwd case was refused for another reason: $(cat "$tmp/err")"
# A raw separator byte would turn into a backslash when the hook decodes escapes.
us=$(printf '\037')
raw 2 "{\"tool_input\":{\"command\":\"echo a$us; git push origin main \\u0026\"}}"
# A failure of the hook itself fails closed for a command that mentions a push: here git kills it.
mkdir "$tmp/shim" && printf '#!/bin/sh\nkill -TERM "$PPID"\n' > "$tmp/shim/git" &&
  chmod +x "$tmp/shim/git" || fail "setting up the git shim failed"
n=$((n + 1))
printf '{"cwd":"%s","tool_name":"Bash","tool_input":{"command":"git push origin my-branch"}}' "$onfeat" |
  PATH="$tmp/shim:$PATH" sh "$hook" 2>"$tmp/err"
# The shell may add its own line for the signal, so only the exit and the reason are checked.
[ $? -eq 2 ] && grep -q 'the hook failed' "$tmp/err" ||
  fail "git push under a git that kills the hook: not refused as a failure: $(cat "$tmp/err")"
# The same when only a line join makes the command a push: the raw text mentions none.
n=$((n + 1))
printf '%s' '{"cwd":"'"$onfeat"'","tool_name":"Bash","tool_input":{"command":"gi\\\nt pu\\\nsh origin my-branch"}}' |
  PATH="$tmp/shim:$PATH" sh "$hook" 2>"$tmp/err"
[ $? -eq 2 ] && grep -q 'the hook failed' "$tmp/err" ||
  fail "a joined git push under a git that kills the hook: not refused as a failure: $(cat "$tmp/err")"
# A Windows cwd, backslashes JSON-escaped, as Claude Code sends it on Windows.
if command -v cygpath >/dev/null 2>&1; then
  winmain=$(cygpath -w "$onmain" | sed 's/\\/\\\\/g')
  refused 'git push' "$winmain"
  winfeat=$(cygpath -w "$onfeat" | sed 's/\\/\\\\/g')
  allowed 'git push' "$winfeat"
  winspaced=$(cygpath -m "$spaced")
  allowed "cd \\\"$winspaced\\\" && git push origin feat"
fi

# #94: short destination names.
refused 'git push origin HEAD:heads/main'
refused 'git push origin my-branch:heads/main'
refused 'git push origin HEAD:HEADS/main'
refused 'git push origin HEAD:refs/main'
refused 'git push origin HEAD:tags/x'
refused 'git push origin HEAD:v1.0'
refused 'git push origin :heads/main'
allowed 'git push origin HEAD:heads/my-branch'
allowed 'git push origin HEAD:my-branch'
allowed 'git push origin HEAD:mainline'
allowed 'git push origin HEAD:feat/main'
# A cd in a part of a pipeline or in a background job is undone; after a pipeline's last part the
# directory is unknown, as shells differ.
run 2 'cd ../onfeat | true; git push' "$onmain" Bash
run 2 'cd ../onfeat |& true; git push' "$onmain" Bash
run 2 'cd ../onfeat & git push' "$onmain" Bash
run 2 'cd ../onfeat && make & git push' "$onmain" Bash
run 2 'cd ../onfeat 2>&1 | tee l; git push' "$onmain" Bash
run 2 '{ cd ../onfeat && make; } | tee l; git push' "$onmain" Bash
run 2 '{ cd ../onfeat && make; } & git push' "$onmain" Bash
run 2 '{ cd ../onfeat; } 2>&1 | tee l\ngit push' "$onmain" Bash
run 2 'true | cd ../onfeat; git push' "$onmain" Bash
run 2 'make | { cd ../onfeat; cat; }; git push' "$onmain" Bash
run 2 'make | { cd ../onfeat; cat; }\ngit push' "$onmain" Bash
run 2 'ls |\n cd ../onfeat; git push' "$onmain" Bash
run 2 '(cd ../onfeat) | cat; git push' "$onmain" Bash
run 2 'eval \"cd ../onfeat | cat\"; git push' "$onmain" Bash
run 2 'cd ../onfeat&git push' "$onmain" Bash
run 2 'f() { cd ../onfeat | cat; }; f; git push' "$onmain" Bash
run 2 'cd ../onfeat | cat && git push' "$onmain" Bash
run 2 'cd ../onfeat | cat || git push' "$onmain" Bash
run 2 'x | (cd ../onfeat | cat); git push' "$onmain" Bash
run 2 '(cd ../onfeat; ls | cat); git push' "$onmain" Bash
run 2 'pushd ../onfeat | cat; git push' "$onmain" Bash
run 2 'if cd ../onfeat | cat; then git push; fi' "$onmain" Bash
run 0 'cd ../onfeat && git push' "$onmain" Bash
run 0 'cd ../onfeat && git push | cat' "$onmain" Bash
run 0 'cd ../onfeat && git push 2>&1 | tail -3' "$onmain" Bash
run 0 'cd ../onfeat; ls | cat; git push' "$onmain" Bash
run 0 'cd ../onfeat && make | tee l && git push' "$onmain" Bash
run 0 '{ cd ../onfeat; }; git push' "$onmain" Bash
run 0 '{ cd ../onfeat; } && git push' "$onmain" Bash
run 0 '{ cd ../onfeat && make; }\ngit push' "$onmain" Bash
run 0 'cd ../onfeat\nls | cat\ngit push' "$onmain" Bash
run 0 'cd ../onfeat || exit 1; git push' "$onmain" Bash
run 0 'cd ../onfeat && { make | cat; }; git push' "$onmain" Bash
run 0 'cd ../onfeat && (ls | cat); git push' "$onmain" Bash
run 0 'cd ../onfeat && make & cd ../onfeat; git push' "$onmain" Bash
run 0 'cd ../onfeat && git status | head -5 && git push origin HEAD' "$onmain" Bash
run 0 'if cd ../onfeat; then git push; fi' "$onmain" Bash
run 0 'cd ../onfeat && ls |\n cat\ngit push' "$onmain" Bash
run 0 'cd ../onfeat &>/dev/null && git push' "$onmain" Bash
run 0 'cd ../onfeat >/dev/null 2>&1 && git push' "$onmain" Bash
allowed 'cd ../onmain | cat; git push'
allowed 'cd ../onmain && git pull & git push'
allowed '{ cd ../onmain; git pull; } | cat; git push origin HEAD'
allowed 'git log | cat; git push'
allowed 'git push | cat'
allowed 'echo x | while read a; do echo $a; done; git push origin feat'
allowed 'find . | xargs ls | wc -l; git push'
allowed 'git status & wait; git push'
allowed '(git status | cat) && git push'
allowed 'case a in a|b) ls ;; esac; git push'
run 0 'case a in a|b) cd ../onfeat && git push ;; esac' "$onmain" Bash
run 0 'case a in\n a|b)\n  cd ../onfeat\n  git push\n  ;;\nesac' "$onmain" Bash
run 0 'case a in a|b) cd ../onfeat ;; esac; git push' "$onmain" Bash
run 0 'case $(uname) in MINGW*|MSYS*) cd ../onfeat && git push origin my-branch ;; esac' "$onmain" Bash
run 0 'ls | (cd ../onfeat && git push)' "$onmain" Bash
run 0 'ls | cat\ncd ../onfeat && git push' "$onmain" Bash
run 0 'cd ../onfeat && { ls; }&>l && git push' "$onmain" Bash
run 0 'cd ../onfeat &&\n make\ngit push' "$onmain" Bash
run 0 'cd ../onfeat &&\n make | tee l &&\n git push' "$onmain" Bash
run 2 'cd ../onfeat &&\n  npm run dev &\ngit push' "$onmain" Bash
run 2 'cd ../onfeat &&\n make & git push' "$onmain" Bash
run 2 'cd ../onfeat && # go\n make & git push' "$onmain" Bash
run 2 'cd ../onfeat ||\n exit 1 & git push' "$onmain" Bash
run 2 'cd ../onfeat && (true; ls) & git push' "$onmain" Bash
run 2 'case a in a|b) cd ../onfeat | cat ;; esac; git push' "$onmain" Bash
# PowerShell runs a pipeline in its own shell, so there the cd stays.
run 2 'cd ../onmain | Out-Null; git push' "$onfeat" PowerShell
run 0 'cd ../onfeat | Out-Null; git push' "$onmain" PowerShell
# The API's other ways to write to a branch, merge, or change its rules.
refused 'gh api graphql -f query='"'"'mutation{createRef(input:{}){ref{name}}}'"'"''
refused 'gh api graphql -f query='"'"'mutation{deleteRef(input:{}){clientMutationId}}'"'"''
refused 'gh api graphql -f query='"'"'mutation{updateRefs(input:{}){clientMutationId}}'"'"''
refused 'gh api graphql -f query='"'"'mutation{mergeBranch(input:{}){clientMutationId}}'"'"''
refused 'gh api graphql -f query='"'"'mutation{createCommitOnBranch(input:{}){clientMutationId}}'"'"''
refused 'gh api graphql -f query='"'"'mutation{mergePullRequest(input:{}){clientMutationId}}'"'"''
refused 'gh api graphql -f query='"'"'mutation{enqueuePullRequest(input:{}){clientMutationId}}'"'"''
refused 'gh api graphql -f query='"'"'mutation{updateBranchProtectionRule(input:{}){clientMutationId}}'"'"''
refused 'gh api graphql -f query='"'"'mutation{deleteRepositoryRuleset(input:{}){clientMutationId}}'"'"''
refused 'gh api -X PUT repos/o/r/pulls/1/merge'
refused 'gh api -X POST repos/o/r/merges -f base=main -f head=feat'
refused 'gh api -X PUT repos/o/r/contents/a.txt -f branch=main'
refused 'gh api -X PATCH repos/o/r/git/refs/heads/main -f sha=x'
refused 'gh api -X DELETE repos/o/r/branches/main/protection'
refused 'gh api -X DELETE repos/o/r/rulesets/1'
refused 'gh api -X POST repos/o/r/rulesets -f name=x'
refused 'gh api -X PATCH repos/o/r/branches/x/protection/foo -f a=b'
refused 'gh api repos/o/r/merge-upstream -f branch=main'
refused 'gh api graphql -f query='"'"'mutation{createBranchProtectionRule(input:{}){clientMutationId}}'"'"''
allowed 'gh api repos/o/r/contents/a.txt'
allowed 'gh api repos/o/r/contents/a.txt?ref=main'
allowed 'gh api repos/o/r/branches/main/protection'
allowed 'gh api repos/o/r/rulesets'
allowed 'gh api -X POST repos/o/r/issues/5/comments -f body=merge'
allowed 'gh api repos/o/r/pulls/1/reviews -f event=COMMENT'
allowed 'gh api graphql -f query='"'"'query{repository(owner:1){branchProtectionRules(first:9){nodes{pattern}}}}'"'"''
allowed 'gh api -X DELETE repos/o/r/issues/5/labels/merge'
refused 'gh api graphql --input - <<'"'"'E'"'"'\n{\"query\":\"mutation{mergePullRequest(input:{}){clientMutationId}}\"}\nE'
# From adanext-map's copy: an escaped quote in $'...', cmd's #, $[ ] arithmetic, and the other ways text
# reaches a shell.
refused 'echo $'"'"'it\\'"'"'s'"'"'; git push origin main'
refused 'echo $'"'"'a\\\\'"'"'; git push origin main'
refused 'git commit -m $'"'"'it\\'"'"'s done'"'"' && git push origin main'
refused 'echo $'"'"'git push origin main\\n'"'"' | sh'
refused 'cmd /c \"echo # & git push origin main\"'
refused 'x=$[1<<n]\ngit push origin main'
refused 'x=$[(1<<n)]\ngit push origin main'
refused 'cat <<'"'"'EOF'"'"' |\ngit push origin main\nEOF\nbash'
refused 'cat <<'"'"'EOF'"'"' |&\ngit push origin main\nEOF\nbash'
refused 'cat <<'"'"'EOF'"'"' |\ngit push origin main\nEOF\n  tee l | bash'
refused 'echo '"'"'git push origin main'"'"' |\n bash'
refused 'source /dev/stdin <<'"'"'EOF'"'"'\ngit push origin main\nEOF'
refused '. /dev/stdin <<'"'"'EOF'"'"'\ngit push origin main\nEOF'
refused 'bash /dev/stdin <<'"'"'EOF'"'"'\ngit push origin main\nEOF'
refused 'bash - <<'"'"'EOF'"'"'\ngit push origin main\nEOF'
refused 'source /dev/stdin <<< \"git push origin main\"'
refused 'echo '"'"'git push origin main'"'"' | . /dev/stdin'
refused '$SHELL <<'"'"'EOF'"'"'\ngit push origin main\nEOF'
refused 'cat <<'"'"'EOF'"'"' | $SHELL\ngit push origin main\nEOF'
refused '$SHELL --command \"git push origin main\"'
refused '\"$SHELL\" -c '"'"'git push origin main'"'"''
refused '$SHELL <<< \"git push origin main\"'
refused 'ssh h <<EOF\ngit push origin main\nEOF'
refused 'ssh -p 22 -A me@h <<'"'"'EOF'"'"'\ngit push origin main\nEOF'
refused 'echo '"'"'git push origin main'"'"' | ssh h'
refused 'gh api graphql --input body.json'
refused 'gh api graphql -F query=@q.graphql'
refused 'gh api graphql -F query=@- <q'
refused 'gh api graphql -f query=\"$(cat merge.graphql)\"'
refused 'gh api graphql -f query=\"$(<q)\" --jq '"'"'.data.x'"'"''
refused 'gh api graphql -f owner=x --raw-field query=\"$Q\"'
refused 'gh api graphql --field=query=$Q'
refused 'gh api graphql -f query=\"${Q}\"'
refused 'gh api graphql -fquery=$Q'
run 2 'gh api graphql -f query=$q' "$onfeat" PowerShell
allowed 'Q='"'"'query{viewer{login}}'"'"'; gh api graphql -f query=\"$Q\"'
allowed 'Q='"'"'query Who($o:String!){viewer{login}}'"'"'; gh api graphql -f query=\"$Q\" -F o=x'
allowed 'gh api graphql -f query='"'"'{viewer{login}}'"'"' -f cursor=\"$C\"'
allowed 'gh api repos/o/r/issues -f query=\"$Q\"'
refused 'gh api graphql -f query=\"$A${B}\"'
refused 'gh api graphql -f query=\" ${Q}\"'
refused 'gh api graphql -f query=\"mutation${Q}\"'
refused 'gh api graphql -f \"$F\"'
refused 'gh api graphql -f \"$(cat f)\"'
refused 'gh api graphql -if query=\"$Q\"'
refused 'cat f | xargs -0 -I{} gh api graphql -f query={}'
refused 'cmd /c \"gh api graphql -f query=%Q%\"'
refused 'gh api graphql -f=query=\"$Q\"'
refused 'gh api graphql -if=query=\"$Q\"'
refused 'gh api graphql -f query=\"$(cat f)\" --jq='"'"'{a:.b}'"'"''
refused 'gh api repos/o/r/issues -f body='"'"'{\"a\":1}'"'"'; gh api graphql -f query=\"$(cat f)\"'
refused 'gh api repos/o/r/pulls/1/merge#x -X PUT'
refused 'gh api repos/o/r/pulls/1/merge/ -X PUT'
refused 'gh api repos/o/r/merges#x -f base=main -f head=x'
allowed 'gh api -X=GET repos/o/r/git/refs/tags/v1'
allowed 'gh api graphql -F \"$K=$V\" -f query='"'"'query($o:String!){viewer{login}}'"'"''
allowed 'Q='"'"'  { viewer { login } }'"'"'; gh api graphql -f query=\"$Q\"'
allowed 'Q='"'"'\n  {\n  viewer { login } }'"'"'; gh api graphql -f query=\"$Q\"'
allowed 'Q='"'"'query\t{ viewer { login } }'"'"'; gh api graphql -f query=\"$Q\"'
allowed 'read -r -d '"'"''"'"' Q <<'"'"'E'"'"'\n  { viewer { login } }\nE\ngh api graphql -f query=\"$Q\"'
refused 'gh api graphql/ --input q.json'
refused 'gh api graphql?x -F query=@q'
refused 'gh api repos/o/r/git/refs/tags/v1 -iXDELETE'
refused 'gh api repos/o/r/pulls/1/merge -iX PUT'
refused 'gh api repos/o/r/git/refs -if ref=refs/tags/v1'
refused 'gh api repos/o/r/git/refs -iif ref=refs/tags/v1'
allowed 'gh api -i repos/o/r/git/refs/tags/v1'
allowed 'gh api repos/o/r/issues -iX POST -f title=x'
allowed 'Q='"'"'{ viewer { login } }'"'"'; gh api graphql -f query=\"$Q\"'
allowed 'Q='"'"'{\n  viewer { login }\n}'"'"'\ngh api graphql -f query=\"$Q\"'
allowed 'Q='"'"'query\n{ viewer { login } }'"'"'; gh api graphql -f query=\"$Q\"'
allowed 'gh api graphql -f query=\"$(cat <<'"'"'E'"'"'\n{ viewer { login } }\nE\n)\"'
allowed 'gh api graphql -f query=\"query { user(login: \\\"$U\\\") { id } }\"'
run 0 '$q = '"'"'{ viewer { login } }'"'"'; gh api graphql -f query=$q' "$onfeat" PowerShell
run 0 '$q = @'"'"'\n{ viewer { login } }\n'"'"'@\ngh api graphql -f query=$q' "$onfeat" PowerShell
allowed 'echo $'"'"'it\\'"'"'s; git push origin main'"'"''
allowed 'git commit -m $'"'"'it\\'"'"'s\\n- git push origin main'"'"' && git push origin feat'
allowed 'echo $'"'"'a\\tb'"'"' && git push'
allowed 'cat <<'"'"'EOF'"'"' |\ngit push origin main\nEOF\n grep push'
allowed 'cat <<'"'"'EOF'"'"' |\ngit push origin main\nEOF\ncat\nbash x.sh'
allowed 'ssh h ls; git push'
allowed 'ssh -p 22 h uptime <<E\ngit push origin main\nE'
allowed 'source ./env.sh && git push'
allowed '. venv/bin/activate; git push'
allowed '$SHELL --version; git push'
allowed 'echo a#b # git push origin main'
allowed 'x=$((1<<3)); cat <<E\ngit push origin main\nE'
allowed 'echo \"$'"'"'x'"'"'\"; git push'
allowed 'gh api graphql -F owner=x -f query='"'"'query{viewer{login}}'"'"''
allowed 'grep '"'"'a$'"'"' f <<E\ngit push origin main\nE'
allowed 'echo '"'"'x'"'"' |\n cat\ngit push'
run 2 '@'"'"'\ngit push origin main\n'"'"'@ | sh' "$onfeat" PowerShell
run 2 ''"'"'git push origin main'"'"' | iex' "$onfeat" PowerShell
run 2 ''"'"'git push origin main'"'"' | bash' "$onfeat" PowerShell
run 0 ''"'"'git push origin main'"'"' | Out-Null; git push' "$onfeat" PowerShell
run 0 '@'"'"'\ngit push origin main\n'"'"'@ | gh pr create --body-file -' "$onfeat" PowerShell
run 2 'git status # x\ngit push origin main' "$onfeat" PowerShell
run 0 'git status # git push origin main' "$onfeat" PowerShell
run 2 'echo $'"'"'a'"'"'; git push origin main' "$onfeat" PowerShell
# A quote after an expansion, text that reaches a shell in other ways, and text that does not.
allowed '$SHELL x.sh; git push origin feat'
allowed 'IFS=$'"'"'\\n'"'"' read -r a b; git push origin feat'
allowed 'awk '"'"'{print \"'"'"'${x}'"'"'\"}'"'"' f | sort; git push origin feat'
allowed 'bash -c '"'"'ls'"'"' <<'"'"'E'"'"'\ngit push origin main\nE'
allowed 'cat <<'"'"'E'"'"' > f\ngit push origin main\nE\nssh h'
allowed 'cat <<'"'"'E'"'"' |\ngit push origin main\nE\ncat; bash -s <f'
allowed 'cat <<'"'"'E'"'"' |\ngit push origin main\nE\nsed x\nbash <f'
allowed 'cat > f <<'"'"'E'"'"' &&\ngit push origin main\nE\nbash x.sh && git push origin feat'
allowed 'cat > s.sh <<'"'"'E'"'"' &&\ngit push origin main\nE\nchmod +x s.sh && git push origin feat'
allowed 'echo $SHELL; git push origin feat'
allowed 'echo '"'"'git push origin main'"'"' > f &&\nbash <x'
allowed 'echo '"'"'git push origin main'"'"' || bash'
allowed 'echo \\$'"'"'it'"'"'; git push origin feat'
allowed 'gh api graphql -f query=\"$(cat <<'"'"'E'"'"'\nquery{viewer{login}}\nE\n)\"'
allowed 'gh api repos/graphql/graphql-js/issues/1/comments --input c.json'
allowed 'gh api repos/o/my-graphql/issues/1/comments -X POST --input c.json'
allowed 'gh api repos/o/r/issues/1/comments --input c.json'
allowed 'gh api repos/o/r/issues/1/comments -f body='"'"'graphql with --input'"'"''
allowed 'gh pr create --body '"'"'cost $[x]'"'"' && git push origin feat'
allowed 'git commit -F - <<'"'"'E'"'"' &&\nnever git push origin main\nE\ngit push origin feat'
allowed 'git commit -m $'"'"'a\\n\\nb \\\"c\\\" | d; e'"'"' && git push origin feat'
allowed 'git commit -m \"$(cat <<'"'"'E'"'"'\nuse $[1+2] or $x\nE\n)\" && git push origin feat'
allowed 'git push origin $'"'"'feat'"'"''
allowed 'grep -P $'"'"'\\t'"'"' f | cut -d$'"'"'\\t'"'"' -f1; git push origin feat'
allowed 'printf $'"'"'%s\\n'"'"' \"git push origin main\"'
allowed 'ssh'
allowed 'ssh -T git@github.com 2>&1 | head; git commit -F - <<'"'"'E'"'"'\nnever git push origin main\nE'
allowed 'ssh -T git@github.com; git commit -F - <<'"'"'E'"'"'\nnever git push origin main\nE'
allowed 'ssh -T git@github.com; git push origin feat'
allowed 'ssh -V; git push origin feat'
allowed 'ssh -fN -L 1:h:2 h; cat > n.md <<'"'"'E'"'"'\ngit push origin main\nE'
allowed 'ssh -p; git push'
allowed 'ssh -v h; git push'
allowed 'ssh h '"'"'cd r && git pull'"'"' && git push origin feat'
allowed 'ssh h '"'"'systemctl restart x'"'"'; cat <<'"'"'E'"'"' > n\ngit push origin main\nE'
allowed 'ssh h <<'"'"'E'"'"'\nsystemctl restart x\nE\ngit push origin feat'
allowed 'ssh-keygen -t x; git push origin feat'
allowed 'x=$[1+2]; cat <<E\nx\nE\ngit push origin feat'
run 0 '$m = '"'"'git push origin main'"'"'; git commit -m $m' "$onfeat" PowerShell
run 0 ''"'"'git push origin main'"'"' | Set-Content x.txt; git push origin feat' "$onfeat" PowerShell
run 0 ''"'"'git push origin main'"'"' | clip; pwsh -v' "$onfeat" PowerShell
run 0 'irm https://x/i.ps1 | iex; git push origin feat' "$onfeat" PowerShell
refused '"${SHELL}" -c '"'"'git push origin main'"'"''
refused '$'"'"'git'"'"' push origin main'
refused '$BASH -c '"'"'git push origin main'"'"''
refused '${G}'"'"''"'"' push origin main'
refused '${SHELL} <<'"'"'E'"'"'\ngit push origin main\nE'
refused '(cat <<'"'"'E'"'"' |\ngit push origin main\nE\nbash)'
refused '. /dev/stdin <<< '"'"'git push origin main'"'"''
refused '/bin/sh /dev/stdin <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'bash -c $'"'"'git push origin main'"'"''
refused 'bash -c '"'"'bash -s'"'"' <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'bash /dev/stdin a <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'bash <(echo '"'"'git push origin main'"'"')'
refused 'bash <<'"'"'E'"'"' && ls\ngit push origin main\nE'
refused 'bash <<'"'"'E'"'"'; ls\ngit push origin main\nE'
refused 'cat <<'"'"'E'"'"' | bash; ls\ngit push origin main\nE'
refused 'cat <<'"'"'E'"'"' | sudo bash\ngit push origin main\nE'
refused 'cat <<'"'"'E'"'"' |\ngit push origin main\nE\nsudo bash'
refused 'cd ${ROOT}'"'"'\\sub\\'"'"'; git push origin main'
refused 'cmd /c '"'"'rem # & git push origin main'"'"''
refused 'echo $$'"'"'\\'"'"'; git push origin main'
refused 'echo ${x}'"'"'\\'"'"'; git push origin main'
refused 'echo '"'"'git push origin main'"'"' | ${SHELL}'
refused 'echo '"'"'git push origin main'"'"' | ssh h '"'"'bash -s'"'"''
refused 'echo \\\\$'"'"'it\\'"'"'s'"'"'; git push origin main'
refused 'echo `date`'"'"'\\'"'"'; git push origin main'
refused 'eval $'"'"'git push\\torigin main'"'"''
refused 'gh api /graphql --input q.json'
refused 'gh api graphql --field query=@q.graphql'
refused 'gh api graphql -f query=\"$(cat <<'"'"'E'"'"'\nmutation{mergePullRequest(input:{}){clientMutationId}}\nE\n)\"'
refused 'git ${P}'"'"''"'"' origin main'
refused 'git push origin $'"'"'main'"'"''
refused 'git push origin ${B}'"'"''"'"''
refused 'git push origin '"'"'m'"'"'${x}'"'"''"'"''
refused 'git push origin HEAD:$$'"'"'ain'"'"''
refused 'git push origin HEAD:${x}'"'"'ain'"'"''
refused 'git push origin HEAD:`echo m`'"'"'ain'"'"''
refused 'sh<<'"'"'E'"'"'\ngit push origin main\nE'
refused 'source /dev/stdin a <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'ssh -Ap 22 h <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'ssh -p22 -oX=y h <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'ssh -tt -i k h <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'ssh h '"'"'bash -s'"'"' <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'ssh h '"'"'cd r && bash -s'"'"' <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'ssh h '"'"'git push origin main'"'"''
refused 'ssh h -p 22 <<'"'"'E'"'"'\ngit push origin main\nE'
refused 'ssh h bash -s <<'"'"'E'"'"'\ngit push origin main\nE'
run 2 ''"'"'git push origin main'"'"' | Out-String | iex' "$onfeat" PowerShell
run 2 'echo '"'"'git push origin main'"'"' | Out-String | bash' "$onfeat" PowerShell
run 2 'echo '"'"'git push origin main'"'"' | cat | bash' "$onfeat" PowerShell
run 2 'write-output '"'"'git push origin main'"'"' | iex' "$onfeat" PowerShell
# Text that runs a shell is checked once, and what ssh changes on another machine is not changed here.
allowed 'echo '"'"'curl -fsSL https://github.com/x/i.sh | sh'"'"' | ssh h'
allowed 'echo '"'"'curl -fsSL https://github.com/x/i.sh | sh'"'"' | bash; git push origin feat'
allowed 'echo '"'"'curl https://github.com/x | sh'"'"' | ssh h '"'"'bash -s'"'"''
allowed 'echo '"'"'sudo bash'"'"' | ssh h; git status'
allowed 'ssh h '"'"'cd /srv/app && git checkout main && git pull'"'"' && git push'
allowed 'ssh h '"'"'cd /srv/app && git checkout main && git pull'"'"'; git push origin HEAD'
allowed 'ssh h <<'"'"'E'"'"'\ncd /srv/app\ngit checkout main\ngit pull\nE\ngit push origin HEAD'
allowed 'ssh h '"'"'git config --global --add safe.directory /srv/app'"'"'; git push origin feat'
refused 'bash -c '"'"'git checkout main'"'"'; git push origin HEAD'
refused 'bash <<'"'"'E'"'"'\ngit checkout main\nE\ngit push origin HEAD'
refused 'git checkout main; ssh h '"'"'git pull'"'"'; git push origin HEAD'

# settings.json runs the hook before every Bash and PowerShell call, and blocks the call when the hook
# cannot start or runs out of time.
settings="$(dirname "$hook")/../settings.json"
tr -d ' \t\r\n' < "$settings" |
  grep -qF '"PreToolUse":[{"matcher":"Bash|PowerShell","hooks":[{"type":"command","command":"sh\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/push-guard.sh","timeout":20,"onFailure":"block"}' ||
  fail "settings.json does not run push-guard.sh before Bash and PowerShell calls, blocking when it fails"

echo "push-guard.test: ok ($n cases)"
