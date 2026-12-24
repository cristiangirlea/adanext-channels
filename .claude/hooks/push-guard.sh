#!/bin/sh
# Before a Bash or PowerShell call: refuse what only the owner does. That is a git push whose
# destination is main or a tag, a force push, any git tag, any gh release, gh pr merge with --auto
# or --admin, and a mutating gh api call on releases or git refs. Exit 2 blocks the call and shows
# the one-line reason; everything else exits 0.
# settings.json's deny rules match spellings, so a new spelling gets through. This reads what the
# command does, and refuses when it cannot tell. It runs under Git Bash on Windows and sh on Linux,
# before every call, so a command without a trigger word, read without quotes, exits before any
# other process starts. Past that: sed for JSON escapes, tr for capitals, an awk for git and home
# variables in the command and in each ! alias, git to resolve a push or an alias, gh to list its
# aliases, and a subshell for the hook's body and for each text it checks as commands.
LC_ALL=C
export LC_ALL
set -f
nl='
'

# One line: a pretty-printed input's newlines are only between JSON tokens.
input=
while IFS= read -r line || [ -n "$line" ]; do input="$input $line"; done

refuse() {
  printf 'push-guard: %s. This is the owner'"'"'s step: hand over the command.\n' "$1" >&2
  exit 2
}
# mentions TEXT: TEXT names a push, a tag, a release, a merge or the API.
mentions() {
  case $1 in
    *[Pp][Uu][Ss][Hh]* | *[Tt][Aa][Gg]* | *[Rr][Ee][Ll][Ee][Aa][Ss][Ee]* | *[Mm][Ee][Rr][Gg][Ee]* | *[Aa][Pp][Ii]*) return 0 ;;
  esac
  return 1
}
# lower WORD: sets lc to WORD in lower case; tr runs only when there is a capital.
lower() {
  case $1 in
    *[A-Z]*) lc=$(printf '%s' "$1" | tr 'A-Z' 'a-z') ;;
    *) lc=$1 ;;
  esac
}
# env_awk: reads a command on stdin; exits 3 with the reason on stdout when it names a GIT_
# variable outside the few that can neither redirect git nor run a command (GIT_TRACE,
# GIT_TERMINAL_PROMPT, ...), even to read it, or when it runs git or gh and names a variable that
# moves git's global configuration (HOME, HOMEDRIVE, HOMEPATH, USERPROFILE, XDG_CONFIG_HOME, in any
# case as on Windows) other than to read it. Reads: $HOME, ${HOME...}, $env:HOME and ${env:HOME}
# when no assignment or foreach binds them, cmd's %HOME%, and a name in a path (/home, home/) or
# joined into a longer word (env:HOME, feat/home-screen) that no assignment follows. A writing
# cmdlet beside an environment drive (Set-Item env:HOME), a home name stuck to an option
# (printf -vHOME), and a cleared or replaced environment (env -i, sudo -H, su, doas) are refused too. The command is
# read several ways: as written and with its line joins removed; each brace group beside a name
# (G{,}IT_DIR) expanded; PowerShell's backticks dropped before or after the expansions; an
# expansion's argument, and a command substitution, kept or dropped; and a backslash dropped or
# read as a slash. An expansion counts as empty, and quotes, backticks, braces and cmd's ^ go, so
# a name in pieces (GI${x}T_DIR, G$( (:) )IT_DIR, $1HOME, H""OME, G\IT_DIR) is whole. Beside git,
# $'\x..' escapes, {a..b} sequences next to a word and a case inside $( ) are refused rather than
# decoded. A name made
# from a variable's value or a command's output is beyond the hook.
env_awk='
function bad(m) { print m; exit 3 }
function isw(c) { return c != "" && index("abcdefghijklmnopqrstuvwxyz0123456789_", c) > 0 }
function isj(c) { return c != "" && index("-./:~", c) > 0 }
# mask(s): s with each character inside quotes or after a backslash turned into x, so that only
# the characters the shell reads as syntax are left.
function mask(s,   r, n, k, c, q) {
  r = ""; q = ""; n = length(s)
  for (k = 1; k <= n; k++) {
    c = substr(s, k, 1)
    if (q == "" && c == "\\" && k < n) { r = r c "x"; k++; continue }
    if (q == "\"" && c == "\\" && k < n) { r = r "xx"; k++; continue }
    if (q != "" && c == q) q = ""
    else if (q == "" && (c == "\"" || c == "'"'"'")) q = c
    else if (q != "") c = "x"
    r = r c
  }
  return r
}
# braces(s): adds s to bx with each {a,b} group expanded that holds no unquoted blank and touches
# a letter, digit, _, quote, } ) $ or backtick (bash never brace-expands ${...}); false past 16.
function braces(s,   ms, off, r, b, e, k, c, a, n, from) {
  ms = mask(s)
  off = 0
  for (;;) {
    r = substr(ms, off + 1)
    if (!match(r, /[A-Za-z0-9_"'"'"'})$`]\{[^{} \t\n]*,[^{} \t\n]*\}|\{[^{} \t\n]*,[^{} \t\n]*\}[A-Za-z0-9_"'"'"'$`]/)) {
      if (nb >= 16) return 0
      bx[++nb] = s
      return 1
    }
    b = off + (substr(r, RSTART, 1) == "{" ? RSTART : RSTART + 1)
    if (b == 1 || substr(ms, b - 1, 1) != "$") break
    off = b
  }
  e = b + index(substr(ms, b + 1), "}")
  n = 0; from = b + 1
  for (k = b + 1; k <= e; k++) {
    c = substr(ms, k, 1)
    if (c == "," || k == e) { a[++n] = substr(s, from, k - from); from = k + 1 }
  }
  for (k = 1; k <= n; k++)
    if (!braces(substr(s, 1, b - 1) a[k] substr(s, e + 1))) return 0
  return 1
}
# psassign(s): s, the text after $env:NAME, assigns it (=, op=, ??=, or a comma: PowerShell sets
# several at once), past blanks and <# #> comments.
function psassign(s,   i, e) {
  while ((i = index(s, "<#")) > 0) {
    e = index(substr(s, i), "#>")
    if (!e) return 1
    s = substr(s, 1, i - 1) " " substr(s, i + e + 1)
  }
  sub(/^[ \t]+/, "", s)
  # A comma lists values (Write-Output $env:A, $env:B) unless an = follows in the statement, which
  # a trailing comma carries on to the next line.
  if (substr(s, 1, 1) == ",") {
    gsub(/,[ \t]*\n/, ",", s)
    sub(/[;|\n].*/, "", s)
    return index(s, "=") > 0
  }
  return s ~ /^(=|[-+*\/%]=|\?\?=)/
}
# dropsubs(s): s without its command substitutions $( ), nested ones too, skipping quoted text
# inside; a $( that never closes stays.
function dropsubs(s,   r, i, k, n, d, c, q) {
  r = ""
  while ((i = index(s, "$(")) > 0) {
    n = length(s); d = 0
    for (k = i + 1; k <= n; k++) {
      c = substr(s, k, 1)
      if (c == "\\") k++
      else if (c == "\"" || c == "'"'"'") {
        q = index(substr(s, k + 1), c)
        if (!q) { k = n + 1; break }
        k += q
      } else if (c == "(") d++
      else if (c == ")" && --d == 0) break
    }
    if (k > n) { r = r substr(s, 1, i + 1); s = substr(s, i + 2); continue }
    r = r substr(s, 1, i - 1) mk
    s = substr(s, k + 1)
  }
  return r s
}
# norm(s, early, drop, bs, keep): s with expansions, quotes and escapes taken out. keep leaves the
# name of each expansion, for the GIT_ check, which refuses a read too. mk stands where an
# expansion was: nothing, or a mark for pieces().
function norm(s, early, drop, bs, keep,   r, m, pre, nm) {
  if (early) gsub(/`/, "", s)
  gsub(/\^/, "", s)
  r = ""
  while (match(s, /\$\{?[Ee][Nn][Vv]:[A-Za-z0-9_`]*\}?/)) {
    m = substr(s, RSTART, RLENGTH)
    pre = substr(s, 1, RSTART - 1)
    s = substr(s, RSTART + RLENGTH)
    nm = m
    sub(/^\$\{?[Ee][Nn][Vv]:/, "", nm)
    sub(/\}$/, "", nm)
    if (keep || psassign(s) || tolower(pre) ~ /foreach[ \t]*\([ \t]*$/) r = r pre " " nm " ="
    else r = r pre " "
  }
  s = r s
  # ${NAME=...} and ${NAME:=...} set NAME.
  r = ""
  while (match(s, /\$\{[A-Za-z_][A-Za-z0-9_]*:?=/)) {
    m = substr(s, RSTART + 2, RLENGTH - 2)
    sub(/:?=$/, "", m)
    r = r substr(s, 1, RSTART - 1) " " m " ="
    s = substr(s, RSTART + RLENGTH)
  }
  s = r s
  if (keep) gsub(/\$/, " ", s)
  else {
    if (drop) {
      gsub(/\$\{[^}]*\}?/, mk, s)
      s = dropsubs(s)
      gsub(/`[^`]*`/, mk, s)
    }
    gsub(/\$\{[#!]?[A-Za-z0-9_]*[-:#%\/^,@+?0-9 ]*/, mk, s)
    gsub(/\$[A-Za-z_][A-Za-z0-9_]*/, mk, s)
    gsub(/\$[0-9@*#?!$-]/, mk, s)
    gsub(/%[^% \t\n;=&|]*%/, mk, s)
  }
  gsub(/\\/, bs ? "/" : "", s)
  gsub(/[$"'"'"'`{}]/, "", s)
  return s
}
# digits(s, n, base): the value of the digits that start s, n at most; nd is how many there are.
function digits(s, n, base,   v, d) {
  v = 0
  for (nd = 0; nd < n; nd++) {
    d = index("0123456789abcdef", tolower(substr(s, nd + 1, 1))) - 1
    if (nd >= length(s) || d < 0 || d >= base) break
    v = v * base + d
  }
  return v
}
# spelt(s): s with a mark where $'"'"'...'"'"' or $"..." opens, and each escape in it that spells a letter,
# and each {a..b} of letters, turned into the (first) letter and a mark.
function spelt(s,   r, i, c, v, k, ms, q) {
  r = ""
  if (index(s, "$'"'"'")) {
    ms = mask(s)
    while ((i = index(ms, "$'"'"'")) > 0) {
      r = r substr(s, 1, i - 1) "\037"
      q = 0
      for (i += 2; (c = substr(s, i, 1)) != "" && c != "'"'"'"; i += k) {
        if (c != "\\") { r = r c; k = 1; continue }
        c = substr(s, i + 1, 1)
        k = 2
        if (c == "x") v = digits(substr(s, i + 2, 2), 2, 16)
        else if (c == "u") v = digits(substr(s, i + 2, 4), 4, 16)
        else if (c == "U") v = digits(substr(s, i + 2, 8), 8, 16)
        else { v = digits(substr(s, i + 1, 3), 3, 8); k = nd ? 1 : 2 }
        if (c == "'"'"'") q = 1
        k += nd
        if (v >= 65 && v <= 90 || v >= 97 && v <= 122) r = r sprintf("%c", v) "\037"
        else r = r " "
      }
      s = substr(s, i + 1)
      ms = q ? mask(s) : substr(ms, i + 1)
    }
    s = r s
    r = ""
  }
  if (index(s, "$\"")) {
    ms = mask(s)
    while ((i = index(ms, "$\"")) > 0) {
      k = index(substr(ms, i + 2), "\"")
      if (!k) break
      r = r substr(s, 1, i - 1) "\037" substr(s, i + 1, k + 1)
      s = substr(s, i + k + 2)
      ms = substr(ms, i + k + 2)
    }
    s = r s
    r = ""
  }
  while (match(s, /\{[A-Za-z]\.\.[A-Za-z][^{} \t\n]*\}/)) {
    r = r substr(s, 1, RSTART - 1) substr(s, RSTART + 1, 1) "\037"
    s = substr(s, RSTART + RLENGTH)
  }
  return r s
}
# pieces(s, early): refuses git, gh or a program that runs text spelt around an expansion, an
# escape or a sequence (g${x}it, b$1ash), which the checks that follow would not know.
function pieces(s, early,   n, a, k, w) {
  mk = "\037"
  s = " " tolower(norm(spelt(s), early, 1, 0, 0)) " "
  mk = ""
  if (s ~ /(^|[\n;|&(])[ \t]*([^ \t\n;|&(]*\/)?(git|gh)(\.exe)?\037+[ \t\n]/) bad("the command spells git or gh beside an expansion, an escape or a sequence, which the hook does not read")
  n = split(s, a, /[^a-z0-9_\037]+/)
  for (k = 1; k <= n; k++) {
    if (a[k] !~ /[a-z]\037+[a-z]/) continue
    w = a[k]
    gsub(/\037/, "", w)
    if (w ~ /^(git|gh|sh|bash|dash|zsh|ksh|ash|pwsh|powershell|cmd|env|eval|exec|sudo|xargs|iex)$/)
      bad("the command spells " w " in pieces, which the hook does not read")
  }
}
# joined(t, i, j): the name from i to before j is in a path (/home, home/) or part of a longer word,
# joined by - . / : or ~ to letters or digits (env:/HOME too), and no assignment (=, op=, ++, --,
# a comma) follows that word.
function joined(t, i, j,   k, c, d, run) {
  k = i - 1
  while (k > 1 && isj(substr(t, k, 1))) k--
  run = substr(t, k + 1, i - 1 - k)
  if (!((run != "" && (isw(substr(t, k, 1)) || index(run, "/"))) || substr(t, j, 1) == "/" ||
        (isj(substr(t, j, 1)) && isw(substr(t, j + 1, 1)))))
    return 0
  k = j
  for (;;) {
    while (isw(substr(t, k, 1))) k++
    if (isj(substr(t, k, 1)) && isw(substr(t, k + 1, 1))) { k++; continue }
    break
  }
  while (k <= length(t) && index(" \t", substr(t, k, 1))) k++
  c = substr(t, k, 1); d = substr(t, k + 1, 1)
  if (c == "=" || c == ",") return 0
  if (index("+-*/%&^|", c) && d == "=") return 0
  if ((c == "+" || c == "-") && d == c && !isw(substr(t, k + 2, 1))) return 0
  if ((c == "<" || c == ">") && d == c && substr(t, k + 2, 1) == "=") return 0
  return 1
}
# gitvars(t): refuses a GIT_ name outside the list; one beside a dot or a slash is part of a file
# name (.git_archival.txt, docs/git_notes.md), not a variable.
# Env:/NAME in PowerShell is the drive, though: it is kept, and so is X:/NAME when the command makes
# a drive. A name stuck to an option letter (env -SGIT_DIR=x) counts too.
function gitvars(t,   n, a, k, w, r) {
  gsub(/[Ee][Nn][Vv]:[.\/][Gg][Ii][Tt]_/, "env: GIT_", t)
  if ((" " tolower(t) " ") ~ /[^a-z0-9_-](new-psdrive|ndr|mount)[^a-z0-9_-]/)
    gsub(/:[.\/][Gg][Ii][Tt]_/, ": GIT_", t)
  gsub(/[.\/][Gg][Ii][Tt]_/, ".", t)
  gsub(/[Gg][Ii][Tt]_[A-Za-z0-9_]*[.\/]/, ".", t)
  n = split(t, a, /[^A-Za-z0-9_]+/)
  for (k = 1; k <= n; k++)
    if (tolower(a[k]) ~ /^(git_|gh_config_dir$)/) gitname(a[k])
  r = " " t
  while (match(r, /[^A-Za-z0-9_-]-[A-Za-z]+[Gg][Ii][Tt]_[A-Za-z0-9_]*/)) {
    w = substr(r, RSTART + 1, RLENGTH - 1)
    r = substr(r, RSTART + RLENGTH)
    sub(/^-[A-Za-z]*[Gg][Ii][Tt]_/, "GIT_", w)
    gitname(w)
  }
}
function gitname(w) {
  if (tolower(w) !~ /^git_(trace[a-z0-9_]*|terminal_prompt|(author|committer)_(name|email|date)|optional_locks|merge_autoedit|flush|advice|curl_verbose|(literal|glob|noglob|icase)_pathspecs)$/)
    bad("the command names " w ", a variable that can change what git or gh reads, which the hook cannot follow")
}
function homevars(t,   lt, r, off, p, q) {
  lt = " " tolower(t) " "
  hv = "[^a-z0-9_](home|homedrive|homepath|userprofile|xdg_config_home)[^a-z0-9_]"
  if (lt ~ /[^a-z0-9_-]-[a-z]+(home|homedrive|homepath|userprofile|xdg_config_home)[^a-z0-9_]/)
    bad("the command runs git or gh and names a home variable inside an option, which can move git'"'"'s global configuration")
  # env reads its own options and assignments up to the program; sudo options may take a value; su,
  # doas and runuser set the target user'"'"'s home whatever their options.
  if (lt ~ /[^a-z0-9_-]env([ \t]+(-[ucs][ \t]+[^ \t\n;|&]+|-[^ \t\n;|&]*|[a-z_][a-z0-9_]*=[^ \t\n;|&]*))*[ \t]+(-[a-z]*i[a-z]*|--i[a-z-]*|-)[ \t\n]/ ||
      (" " t " ") ~ /[^A-Za-z0-9_-]sudo([ \t]+(-[ugCDprtTUh][ \t]+[^ \t\n;|&]+|-[^ \t\n;|&]*))*[ \t]+-([A-Za-z]*[Hi][A-Za-z]*|-login|-set-home)[ \t\n]/ ||
      lt ~ /[^a-z0-9_-](su|doas|runuser)[ \t\n]/)
    bad("the command runs git or gh with a cleared or replaced environment, which can move git'"'"'s global configuration")
  if (lt ~ /[^a-z0-9_](env:|environment|new-psdrive|ndr|mount)/ && lt ~ hv &&
      lt ~ /[^a-z0-9_-](set-item|new-item|remove-item|clear-item|set-content|add-content|clear-content|copy-item|move-item|rename-item|set-variable|new-variable|si|ni|ri|rm|rd|rmdir|del|erase|cli|sc|ac|clc|cpi|copy|cp|mi|move|mv|rni|ren|set|sv|nv)[^a-z0-9_-]/)
    bad("the command runs git or gh and writes beside the environment drive and a home variable, which can move git'"'"'s global configuration")
  r = lt; off = 0
  while (match(r, hv)) {
    p = off + RSTART + 1
    q = off + RSTART + RLENGTH - 1
    if (!joined(lt, p, q))
      bad("the command runs git or gh and names " substr(t, p - 1, q - p) " other than to read it, which can move git'"'"'s global configuration")
    off = q - 1
    r = substr(lt, off + 1)
  }
}
{ s = NR == 1 ? $0 : s "\n" $0 }
END {
  v[1] = s
  nv = 1
  j = s
  gsub(/\\\n/, "", j)
  gsub(/`\n/, "", j)
  if (j != s) v[++nv] = j
  nb = 0
  for (i = 1; i <= nv; i++)
    if (!braces(v[i])) bad("the command has more brace alternatives than the hook reads")
  # Only the readings that can differ: backticks, ${ or $(, a backslash.
  ne = index(s, "`") ? 1 : 0
  nd = index(s, "${") || index(s, "$(") || ne ? 1 : 0
  nbs = index(s, "\\") ? 1 : 0
  m = 0
  for (i = 1; i <= nb; i++)
    for (e = 0; e <= ne; e++)
      for (b = 0; b <= nbs; b++) {
        gitvars(norm(bx[i], e, 0, b, 1))
        for (d = 0; d <= nd; d++) t[++m] = norm(bx[i], e, d, b, 0)
      }
  rungit = (" " tolower(s) " ") ~ /[^a-z0-9_](git|gh)[^a-z0-9_]/
  for (k = 1; k <= m; k++) {
    gitvars(t[k])
    if ((" " tolower(t[k]) " ") ~ /[^a-z0-9_](git|gh)[^a-z0-9_]/) rungit = 1
  }
  for (i = 1; i <= nv; i++)
    for (e = 0; e <= ne; e++) pieces(v[i], e)
  if (!rungit) exit 0
  # Spellings the readings above do not decode: refused beside git rather than read.
  for (i = 1; i <= nv; i++) {
    if (v[i] ~ /\$'"'"'([^'"'"'\\]|\\.)*\\([xuUc]|[1-7]|0[0-7])/)
      bad("the command spells text with $'"'"'\\x'"'"' escapes beside git, which the hook does not read")
    if (v[i] ~ /[A-Za-z0-9_"'"'"'})$`]\{[^{} \t\n]*\.\.[^{} \t\n]*\}|\{[^{} \t\n]*\.\.[^{} \t\n]*\}[A-Za-z0-9_"'"'"'$`]/)
      bad("the command builds a word from a {a..b} sequence beside git, which the hook does not read")
    if (v[i] ~ /\$\(([^)]*[ \t\n;(|&])?case[ \t\n]/)
      bad("the command runs case inside $( ) beside git, which the hook does not read")
  }
  for (k = 1; k <= m; k++) homevars(t[k])
}'
# prog WORD: sets w to the program WORD names, without its directory or .exe, in lower case.
prog() {
  p=${1##*/}
  lower "${p##*\\}"
  w=${lc%.exe}
}

# in_time: between steps, ends the check once it has run for 10 seconds: settings.json gives the hook 20, and one
# that is stopped there refuses nothing. A text with no word of what it guards goes through.
in_time() {
  case ${BASH_VERSION:+${SECONDS-}} in
    '') now=$(date +%s) t0=${t0:-$now} ;;
    *) now=$SECONDS t0=0 ;;
  esac
  [ "$((now - t0))" -lt 10 ] || too_long
}
too_long() {
  unquote "$input"
  { mentions "$input$joined" || in_pieces "$input$nl$joined"; } && input=git
  case $input$joined in
    *[Gg][Ii][Tt]* | *[Gg][Hh][\ .\	]*)
      refuse "the command takes too long to check: write its text to a file first, and run git or gh on its own" ;;
  esac
  exit 0
}
# in_pieces TEXT: an expansion, an escape or a sequence can stand inside git or gh in it.
in_pieces() {
  case $1 in
    *[Gg][\$\`%\{]* | *[Gg][Ii][\$\`%\{]* | *\{[A-Za-z]..* | *\$\'*) return 0 ;;
  esac
  return 1
}
# unquote TEXT: sets joined to TEXT without its quotes and escapes, which the shell drops inside a
# word (g''it). It splits the text at them and joins it again, which needs no process.
unquote() {
  oifs=$IFS
  IFS="'\"\\^"
  set -- $1
  IFS=
  joined="$*"
  IFS=$oifs
}

# json_read: t starts just after a string's opening quote. Takes the string off t and sets val to
# it, still escaped. It ends at the first quote that an odd run of backslashes does not escape.
json_read() {
  val=
  while :; do
    case $t in *'"'*) ;; *) return 1 ;; esac
    head=${t%%\"*}
    t=${t#*\"} ci=$((ci + 1))
    case $ci in *00) in_time ;; esac
    h=$head
    while :; do case $h in *'\\') h=${h%??} ;; *) break ;; esac; done
    case $h in
      *'\') val=$val$head'"' ;;
      *) val=$val$head; return 0 ;;
    esac
  done
}
# json_skip: takes one value of any kind off the front of t.
json_skip() {
  jd=0
  while :; do
    jp=${t%%[\"\{\}\[\],]*}
    t=${t#"$jp"}
    case $t in
      '"'*) t=${t#\"}; json_read || return 1 ;;
      [\{\[]*) t=${t#?} jd=$((jd + 1)); continue ;;
      [\}\]]*) [ "$jd" -gt 0 ] || return 0; t=${t#?} jd=$((jd - 1)) ;;
      ,*) [ "$jd" -gt 0 ] || return 0; t=${t#,}; continue ;;
      *) return 1 ;;
    esac
    [ "$jd" -gt 0 ] || return 0
  done
}
# json_object FUNC: t is just inside an object. Takes the rest of it off t, calling FUNC KEY with t
# at each value; FUNC takes the value off. A \u escape in a key can spell any name: such a key fails.
json_object() {
  while :; do
    t=${t#"${t%%[![:space:]]*}"}
    case $t in '"'*) t=${t#\"} ;; *) return 1 ;; esac
    json_read || return 1
    case $val in *'\u'*) return 1 ;; esac
    t=${t#"${t%%[![:space:]]*}"}
    case $t in :*) t=${t#:} ;; *) return 1 ;; esac
    t=${t#"${t%%[![:space:]]*}"}
    "$1" "$val" || return 1
    t=${t#"${t%%[![:space:]]*}"}
    case $t in
      ,*) t=${t#,} ;;
      '}'*) t=${t#?}; return 0 ;;
      *) return 1 ;;
    esac
  done
}
# json_top KEY, json_tool KEY: FUNCs for the input's own keys and for those of its tool_input. A
# key that repeats replaces the earlier one, as in a JSON parser.
json_top() {
  case $1 in
    tool_input)
      jread= jcmd=
      case $t in '{'*) t=${t#\{}; json_object json_tool ;; *) json_skip ;; esac ;;
    cwd) json_text && jcwd=$val ;;
    tool_name) json_text && jtool=$val ;;
    *) json_skip ;;
  esac
}
json_tool() {
  case $1 in
    command)
      jread= jcmd=
      case $t in '"'*) t=${t#\"}; json_read && jread=1 jcmd=$val ;; *) json_skip ;; esac ;;
    *) json_skip ;;
  esac
}
# json_text: takes one value off t; sets val to it if it is a string, and to nothing if not.
json_text() {
  case $t in '"'*) t=${t#\"}; json_read ;; *) val=; json_skip ;; esac
}
# json_load: one pass over the input, as each read of a long command costs seconds. Sets jcmd, jcwd
# and jtool to their still-escaped strings; fails unless the input is read and has a command.
json_load() {
  jread= jcmd= jcwd= jtool=
  t=${input#"${input%%[![:space:]]*}"}
  case $t in '{'*) t=${t#\{} ;; *) return 1 ;; esac
  json_object json_top && [ -n "$jread" ]
}
# unescape: JSON escapes decoded, a line at a time. An escaped backslash is set aside first, so it
# cannot start another escape. Newlines stay: check_cmd knows which ones a backslash (sh) or a
# backtick (PowerShell) takes away. CRLF and a lone CR are newlines (PowerShell ends a line at a CR). A tab stays a tab: in quotes it is part of the word. Other control
# characters: spaces.
unescape() {
  sed -e 's/\\\\/'"$soh"'/g' -e 's/\\r\\n/\\n/g' -e 's/\\r/\\n/g' \
    -e 's/\\n/\'"$nl"'/g' \
    -e 's/\\t/	/g' -e 's/\\"/"/g' -e 's/\\\//\//g' -e 's/\\[bf]/ /g' \
    -e 's/\\u0026/\&/g' -e 's/\\u003[cC]/</g' -e 's/\\u003[eE]/>/g' -e "s/\\\\u0027/'/g" \
    -e 's/\\u[0-9a-fA-F]\{4\}/ /g' -e 's/'"$soh"'/\\/g'
}

# use_lang LANG: how the text is quoted: sh (\ escapes), ps (PowerShell, ` escapes) or cmd (none,
# and ' is no quote).
use_lang() {
  lang=$1
  case $1 in sh) esc='\' ;; ps) esc='`' ;; *) esc= ;; esac
}

# first TEXT: sets fc to TEXT's first character. Taking the rest off the whole text costs its length
# squared, so only the part before its first blank is used.
first() {
  case $1 in
    "$nl"*) fc=$nl ;;
    ' '*) fc=' ' ;;
    '	'*) fc='	' ;;
    *) fl=${1%%[\ \	$nl]*} fc=${fl%"${fl#?}"} ;;
  esac
}
# after TEXT PREFIX: sets rest to TEXT without PREFIX. bash tries every shorter prefix first, which for
# a long one costs its length squared, so it takes the rest by position there. dash has no such form
# and must not read it, hence the eval of a fixed text.
after() {
  case ${BASH_VERSION:+${#2}} in
    ???*) eval 'rest=${1:${#2}}' ;;
    *) rest=${1#"$2"} ;;
  esac
}

# words TEXT: sets wl to the words of one simple command, each followed by $soh, with one level of
# quotes taken off. Outside quotes, blanks and newlines end a word, and commas outside sh
# (PowerShell's argument arrays). A redirection is no word, wherever it stands (main>log, >log git
# push, 2>&1): it is left out, and rl gets the files written to, each followed by $soh. A here-string
# stays, as a shell runs it.
words() {
  ws=$1 wl= rl= wr= wd= wq= wm=o
  while :; do
    case $wm in
      o) wp=${ws%%[\"\'\\\`\ \	,\<\>$nl]*} ;;
      s) wp=${ws%%\'*} ;;
      *) wp=${ws%%[\"\\\`]*} ;;
    esac
    after "$ws" "$wp"
    wd=$wd$wp ws=$rest
    [ -n "$ws" ] || break
    first "$ws"
    wc=$fc ws=${ws#?}
    case $wm$wc in
      s\' | d\") wm=o ;;
      o\') if [ "$lang" = cmd ]; then wd=$wd$wc; else wm=s wq=1; fi ;;
      o\") wm=d wq=1 ;;
      [od]\\ | [od]\`)
        if [ "$wc" = "$esc" ]; then
          first "$ws"
          wn=$fc ws=${ws#?}
          # In sh's double quotes, \ escapes only " \ $ and `.
          case $wm$lang$wn in dsh[\"\\\$\`]) ;; dsh*) wn=$wc$wn ;; esac
          wd=$wd$wn
        else
          wd=$wd$wc
        fi ;;
      o,) if [ "$lang$commas" = sh ] || [ "$lang$commas" = sh1 ]; then wd=$wd$wc; else word_end; fi ;;
      o\< | o\>)
        # A number just before it (2>), or PowerShell's *, belongs to it.
        case $wq$lang$wd in 1*) word_end ;; ps\*) ;; *) case $wd in *[!0-9]*) word_end ;; esac ;; esac
        wd= wq= wr=$wc
        while :; do case $ws in \<*) wr=$wr'<' ;; \>*) wr=$wr'>' ;; \&*) ;; *) break ;; esac; ws=${ws#?}; done
        [ "$wr" = '<<<' ] && wr= ;;
      *) word_end ;;
    esac
  done
  word_end
}
word_end() {
  if [ -n "$wd$wq" ]; then
    case $wr in '') wl=$wl$wd$soh ;; *\>*) rl=$rl$wd$soh ;; esac
    wr=
  fi
  wd= wq=
}

# git_in_dir ARGS: git in the directory the command runs in, with the command's own -C, -c and
# --git-dir options. Fails with 128, as git does, when that directory is unknown. git may fetch an
# object it lacks by running a program those options name (remote.<name>.uploadpack, an ext:: URL),
# which would run it before the command is even allowed: no fetching, and no protocol.
git_in_dir() {
  [ -n "$dir" ] || return 128
  IFS=$soh
  GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL=none git -C "$dir" $gopts "$@" 2>/dev/null
  gs=$?
  IFS=' '
  return $gs
}
# cfg_get ARGS: sets cv to git config ARGS in the repository; fails when the key is missing, and
# refuses when git cannot read the configuration or the value, so an error never reads as unset.
cfg_get() {
  cv=$(git_in_dir config "$@")
  case $? in
    0) return 0 ;;
    1) return 1 ;;
  esac
  refuse "cannot read git's configuration ($*)"
}
# check_env TEXT: refuses a GIT_ or home variable that env_awk finds in TEXT.
check_env() {
  ev=$(printf '%s' "$1" 2>/dev/null | awk "$env_awk" 2>/dev/null)
  case $? in
    0) ;;
    3) refuse "$ev" ;;
    *) refuse "the hook could not check the command for git and home variables" ;;
  esac
}
# nest FUNC ARGS: runs a check in a subshell, as the checks share their variables. A refusal
# stands, and what the checked text changes still counts after it: chg is w (settings) or m (the
# branch), ghwrote a gh alias, nd the directory, for eval, a shell in it reads this command's input,
# and track an upstream. The status is 10 and 1, 2, 4, 8, 16 and 32.
nest() {
  (
    chg= odir=$dir shin=
    "$@"
    ns=10
    [ "$odir" = "$dir" ] || ns=18
    case $chg in w) ns=$((ns + 1)) ;; m) ns=$((ns + 2)) ;; esac
    [ -z "$ghwrote" ] || ns=$((ns + 4))
    [ -z "$shin" ] || ns=$((ns + 16))
    [ -z "$track" ] || ns=$((ns + 32))
    exit "$ns"
  )
  ns=$?
  case $ns in
    [1-6][0-9] | 7[0-2]) ;;
    *) [ "$ns" -ne 0 ] || ns=1; exit "$ns" ;;
  esac
  nd= nin=
  [ "$ns" -lt 42 ] || track=1 ns=$((ns - 32))
  [ "$ns" -lt 26 ] || nin=1 ns=$((ns - 16))
  [ "$ns" -lt 18 ] || nd=1 ns=$((ns - 8))
  [ "$ns" -lt 14 ] || ghwrote=1 ns=$((ns - 4))
  case $ns in
    11) wrote=1 chg=w ;;
    12) moved=$soh?$nl$moved; [ "$chg" = w ] || chg=m ;;
  esac
  [ -z "$nin" ] || shell_input
}
# afar FUNC ARGS: runs a check of what another machine runs, whose settings and branch are not ours.
afar() {
  kw=$wrote km=$moved kc=$chg kg=$ghwrote kt=$track
  "$@"
  wrote=$kw moved=$km chg=$kc ghwrote=$kg track=$kt
  [ -z "$shin" ] || shin=2
}
# as_lang LANG TEXT: checks TEXT as commands of LANG; for nest.
as_lang() {
  use_lang "$1"
  [ -z "$xtok" ] || xout=$xtok
  case $2 in *"\$'"* | *'$"'*) check_env "$2" ;; esac
  check_cmd "$2"
}
# as_cmd TEXT: for nest, checks TEXT as cmd reads it. ^ escapes the next character and goes, but in
# quotes it stays, so a ^" is read both as a quote and as none.
as_cmd() {
  cq=$1
  case $1 in *'^"'*)
    while :; do case $cq in *'^"'*) cq=${cq%%'^"'*}${cq#*'^"'} ;; *) break ;; esac; done
    nest as_lang cmd "$(no_caret "$cq")" ;;
  esac
  as_lang cmd "$(no_caret "$1")"
}
no_caret() {
  IFS=^
  set -- $1
  IFS=
  printf '%s' "$*"
}
# check_value KEY VALUE: a setting or variable whose value git or gh may run (core.editor, EDITOR,
# a pager) is checked as commands. One word cannot push.
check_value() {
  lower "$1"
  case $lc in user.* | alias.*) return 0 ;; esac
  case $2 in *[\ \	\;\&\|\$$nl]*) nest as_lang sh "${2#!}" ;; esac
}
# check_vars WORDS: the program variables a simple command sets: EDITOR=..., export PAGER=...,
# $env:EDITOR = ..., Set-Item Env:EDITOR ..., and cmd's set EDITOR=a b.
check_vars() {
  case "$*" in
    *[Ee][Dd][Ii][Tt][Oo][Rr]* | *[Vv][Ii][Ss][Uu][Aa][Ll]* | *[Pp][Aa][Gg][Ee][Rr]* | *[Bb][Rr][Oo][Ww][Ss][Ee][Rr]* | \
      *[Aa][Ss][Kk][Pp][Aa][Ss][Ss]* | *[Ll][Ee][Ss][Ss][Oo][Pp][Ee][Nn]*) ;;
    *) return 0 ;;
  esac
  while [ $# -gt 0 ]; do
    t=$1
    shift
    case ${t%%=*} in
      *[Ee][Dd][Ii][Tt][Oo][Rr] | *[Vv][Ii][Ss][Uu][Aa][Ll] | *[Pp][Aa][Gg][Ee][Rr] | *[Bb][Rr][Oo][Ww][Ss][Ee][Rr] | \
        *[Aa][Ss][Kk][Pp][Aa][Ss][Ss] | *[Ll][Ee][Ss][Ss][Oo][Pp][Ee][Nn]) ;;
      *) continue ;;
    esac
    case $t in
      *=*) if [ "$lang" = cmd ]; then check_value x "${t#*=} $*"; else check_value x "${t#*=}"; fi ;;
      *[Ee][Nn][Vv]:*) for t; do check_value x "$t"; done ;;
    esac
  done
}
current_branch() {
  b=$(git_in_dir rev-parse --abbrev-ref HEAD) && [ -n "$b" ] && [ "$b" != HEAD ] && printf '%s' "$b"
}

# check_cmd TEXT: each simple command in TEXT, split at ; | & ( ) { } and newlines outside quotes.
# A command substitution, $( ) or sh's backticks, in double quotes too, is checked as commands, and
# the command around it gets a $ where it was, as what it adds cannot be seen. A comment is skipped,
# and so is a heredoc's body, unless its word is unquoted and the body has a substitution: then the
# body is checked as commands.
check_cmd() {
  cs=$1 cur= md=o stk= dstk= qstk= lastc= hdq= commas= shin= echoed= ld=$dir pd=$dir pipe= aop= gstk=
  while [ -n "$cs" ]; do
    case $md in
      o) pre=${cs%%[\;\|\&\(\)\{\}\<\#\"\'\\\`$nl]*} ;;
      s) pre=${cs%%\'*} ;;
      c) pre=${cs%%[\'\\]*} ;;
      *) pre=${cs%%[\"\\\`\(]*} ;;
    esac
    after "$cs" "$pre"
    cur=$cur$pre cs=$rest
    # Only a blank before the next character matters, not which letter.
    case $pre in '') ;; *[\ \	$nl]) lastc=' ' ;; *) lastc=x ;; esac
    [ -n "$cs" ] || break
    first "$cs"
    ch=$fc cs=${cs#?} ci=$((ci + 1))
    case $ci in *[05]0) in_time ;; esac
    case $md$ch in
      [sc]\' | d\") cur=$cur$ch md=o ;;
      c\\)
        # As a plain '...' would hold it.
        first "$cs"
        cs=${cs#?}
        case $fc in \') cur="$cur'\\''" ;; \\) cur=$cur$fc ;; n) cur=$cur$nl ;; t) cur="$cur	" ;; *) cur=$cur$ch$fc ;; esac ;;
      o[\'\"])
        # $'...', unless the $ is escaped, half of $$, or what is left of an expansion before it.
        case $ch$lang$pre in
          \'sh*\$\$) ;;
          \'sh*\$) cur=${cur%?}$ch md=c lastc=$ch; continue ;;
        esac
        case $lang$cur in
          ps*@)
            hl=${cs%%"$nl"*}
            case $hl in
              *[!\ \	]*) ;;
              *) case $cs in *"$nl$ch@"*) here_string; lastc=$ch; continue ;; esac ;;
            esac ;;
        esac
        [ "$ch" = '"' ] || { cur=$cur$ch; [ "$lang" = cmd ] || md=s; }
        [ "$ch" = "'" ] || cur=$cur$ch md=d ;;
      [od]\\ | [od]\`)
        # sh removes a backslash and the newline after it, here but not in single quotes or a
        # quoted heredoc: what comes next carries on from what came before.
        first "$cs"
        if [ "$ch$lang$fc" = "\\sh$nl" ]; then
          cs=${cs#?}
          continue
        fi
        # PowerShell's line continuation.
        if [ "$md$ch$lang$fc" = "o\`ps$nl" ]; then
          cur="$cur " cs=${cs#?} lastc=' '
          continue
        fi
        if [ "$ch" = "$esc" ]; then
          cur=$cur$ch$fc cs=${cs#?}
        elif [ "$ch$lang" = '`sh' ]; then
          case $md$stk in
            o[OD]*) check_part "$cur"; sub_end ;;
            o*) backtick_open; cur="$cur\$"; sub_start O ;;
            *) backtick_open; cur="$cur\$"; sub_start D ;;
          esac
        else
          cur=$cur$ch
        fi ;;
      d\() case $cur in *'$') cur=$cur$ch; sub_start d ;; *) cur=$cur$ch ;; esac ;;
      o\()
        # A ( straight after another one, as in $(( or ((, opens arithmetic, and so does any ( inside
        # it: a << there is a shift.
        case $stk in
          a*) sub_start a ;;
          *) if [ "$lastc" = '(' ] && [ -z "$cur" ]; then sub_start a; else cur=$cur$ch; sub_start o; fi ;;
        esac ;;
      o\)) check_part "$cur"; case $stk in [oda]*) sub_end ;; *) cur= pipe= aop= pd=$dir ld=$dir ;; esac ;; # or a case pattern's
      o\#)
        case $lastc$lang in
          *cmd) cur=$cur$ch ;;
          sh | ps | [\ \	\;\&\|\(\)]* | "$nl"*) case $cs in *"$nl"*) cs=$nl${cs#*"$nl"} ;; *) cs= ;; esac ;;
          *) cur=$cur$ch ;;
        esac ;;
      o\& | o\|)
        case $lang$ch$cs in
          sh\&\&* | sh\|\|*) cs=${cs#?}; check_part "$cur"; cur= echoed=; pipe_end; aop=1; [ -n "$hdq" ] || shin= ;;
          *)
            case $ch$cur in
              *"${esc:-$soh}"[\<\>]) check_part "$cur"; cur= ;;
              \&*[\<\>]) cur=$cur$ch ;; # 2>&1
              \|*\>) ;; # >|
              \&) [ "$lastc" = '|' ] || { echoed=; case $cs in \>*) ;; *) job_end ;; esac; } ;; # |&
              *)
                case $lang$ch$cs in
                  sh\&\>*) cur="$cur >" cs=${cs#?} ;; # &>log
                  *)
                    check_part "$cur"
                    cur=
                    if [ "$ch" = '|' ]; then undo_dir "$pd" "$pd"; pipe=1 aop=1; else echoed=; job_end; fi ;;
                esac ;;
            esac ;;
        esac ;;
      o\<)
        # PowerShell's <# block comment #>
        case $lang$cs in ps\#*) case $cs in *'#>'*) cs=${cs#*'#>'} ;; *) cs= ;; esac; lastc=' '; continue ;; esac
        cur=$cur$ch
        skip_joins
        case $lang$cs in
          sh\<\<*) cur=$cur'<<' cs=${cs#??} ;; # <<<, a here-string
          sh\<*) cs=${cs#?}; cur=$cur'<'; case $stk in a*) ;; *) heredoc_start ;; esac ;;
        esac ;;
      o\{) brace ;;
      o\})
        check_part "$cur"
        cur= echoed=
        pipe_end
        if [ -n "$gstk" ]; then
          ld=${gstk%%"$soh"*} gstk=${gstk#*"$soh"}
          pd=${gstk%%"$soh"*} gstk=${gstk#*"$soh"}
          pipe=${gstk%%"$soh"*} gstk=${gstk#*"$soh"}
        fi ;;
      o"$nl")
        check_part "$cur"
        # A list goes on after a |, && or || at the end of a line.
        case $cur in *[!\ \	]*) aop= ;; esac
        [ -n "$aop" ] || { list_end; echoed=; }
        cur=; heredoc_skip; shin= ;;
      *) check_part "$cur"; cur= echoed=; list_end; [ -n "$hdq" ] || shin= ;;
    esac
    lastc=$ch
  done
  check_part "$cur"
  while [ -n "$stk" ]; do sub_end; check_part "$cur"; done
  pipe_end
  return 0
}
# A cd in a part of a pipeline, or in a background job, changes nothing for what follows it in sh. ld
# and pd are the directories where the current list and the current pipeline began, pipe is set in a
# pipeline, and aop right after a |, && or ||. Shells differ on the last part of a pipeline, so a cd there
# leaves the directory unknown.
undo_dir() {
  case $lang in sh) [ "$dir" = "$1" ] || dir=$2 pstk= pdir= ;; esac
}
pipe_end() {
  [ -z "$pipe" ] || undo_dir "$pd" ''
  pipe= aop= pd=$dir
}
list_end() {
  pipe_end
  ld=$dir
}
job_end() {
  undo_dir "$ld" "$ld"
  pipe=
  list_end
}
# group_start: a { begins a group, whose } brings these back.
group_start() {
  gstk=$ld$soh$pd$soh$pipe$soh$gstk
  ld=$dir pd=$dir pipe= aop=
}
# brace: after a { outside quotes. ${...} is part of the word around it and leaves its $. In sh a {
# starts a group only as a word of its own where a command starts. {a,b} and {a..b} leave a $, as
# what they add cannot be seen, and are also read as the words they make, as they can name the program;
# any other {...} is text (HEAD^{commit}, xargs's {}). Elsewhere a { starts a command.
brace() {
  bb=
  case $cs in *\}*) bb=${cs%%\}*} ;; esac
  case $cur$lang in
    *'$sh' | *'$ps')
      case $bb in
        '' | *[\$\(\`\"\'\\\{$nl]*) ;;
        *)
          # ${x:-git push} runs its words when it is the program.
          case $bb in *[-+=]*\ *) nest as_lang "$lang" "${bb#*[-+=]}" ;; SHELL | BASH) cur=$cur$bb ;; esac
          cs=${cs#*\}}
          return ;;
      esac ;;
    *sh)
      case $cur in
        *[!\ \	]*) ;;
        *) case $cs in '' | [\ \	$nl]*) cur=; group_start; return ;; esac ;;
      esac
      case $cs in
        *\}*)
          case $bb in
            *[\$\(\)\`\"\'\\\{\ \	\;\&\|\<\>$nl]*) ;;
            *,* | *..*)
              cs=${cs#*\}}
              # The words it makes, when it stands alone.
              while :; do case $bb in *,*) bb="${bb%%,*} ${bb#*,}" ;; *) break ;; esac; done
              case $cur in
                *[!\ \	]*)
                  case $cur in *[\ \	]) nest check_part "$cur$bb" ;; esac
                  cur=$cur\$ ;;
                *) cur=$cur$bb ;;
              esac
              return ;;
            *) cs=${cs#*\}} cur="$cur{$bb}"; return ;;
          esac ;;
      esac
      # A group the hook does not read ({a,"b c"}) hides what it adds. Its commas may end words.
      commas=1
      case $cur in *[!\ \	]*) cur=$cur\$ ;; esac ;;
  esac
  check_part "$cur"
  cur=
  group_start
}
# here_string: takes a PowerShell here-string (@' or @", lines, then '@ or "@) off the text, and puts
# its text in the command as one quoted word. A quote inside it ends nothing.
here_string() {
  hl=${cs%%"$nl$ch@"*}
  cs=${cs#*"$nl$ch@"}
  case $ch$hl in \"*'$('*) nest check_cmd "$hl" ;; esac
  hbody=
  case $ch in \') he="''" ;; *) he='`"' ;; esac
  while :; do case $hl in *"$ch"*) hbody=$hbody${hl%%"$ch"*}$he hl=${hl#*"$ch"} ;; *) break ;; esac; done
  cur=${cur%@}$ch$hbody$hl$ch
}
# backtick_open: inside backticks the shell first halves every run of backslashes, even in single
# quotes, and shells differ on what the rest does to a newline. Any such run after this point is refused.
backtick_open() {
  case $cs in *'\\'"$nl"*) refuse "backslashes before a newline inside backticks cannot be read" ;; esac
}
# skip_joins: in sh, takes any backslash and newline at the front of the text off it.
skip_joins() {
  [ "$lang" = sh ] || return 0
  while :; do case $cs in \\"$nl"*) cs=${cs#??} ;; *) return 0 ;; esac; done
}
# heredoc_start: after <<, queues the heredoc's word, if it has one: u or q (unquoted, quoted), - or _ (<<- or <<),
# then the word without its quotes.
heredoc_start() {
  skip_joins
  # A heredoc's word starts with a letter, _, a quote or a backslash: $((1<<3)) is arithmetic.
  hw=${cs#-}
  hw=${hw#"${hw%%[!\ \	]*}"}
  case $hw in [A-Za-z_\'\"\\]*) ;; *) return 0 ;; esac
  case $cur$stk in *'$['*) refuse "a << after a \$[ can be a shift or a heredoc" ;; esac
  hd=_
  case $cs in -*) hd=- cs=${cs#-} cur=$cur- ;; esac
  hb=
  while :; do
    hp=${cs%%[!\ \	]*}
    hb=$hb$hp cs=${cs#"$hp"}
    case $cs in \\"$nl"*) cs=${cs#??} ;; *) break ;; esac
  done
  # The word ends at a blank or an operator outside quotes, and loses one level of quotes.
  hr=$cs hw= hq=u
  while :; do
    hp=${hr%%[\'\"\\\ \	\;\|\&\<\>\(\)$nl]*}
    hw=$hw$hp hr=${hr#"$hp"}
    case $hr in
      \'*) hr=${hr#?} hp=${hr%%\'*} hw=$hw$hp hr=${hr#"$hp"} hr=${hr#\'} hq=q ;;
      \"*)
        hr=${hr#?} hq=q
        while :; do
          hp=${hr%%[\"\\]*} hw=$hw$hp hr=${hr#"$hp"}
          case $hr in
            \\*)
              hr=${hr#?} hc=${hr%"${hr#?}"} hr=${hr#?}
              case $hc in "$nl") ;; [\"\\\$\`]) hw=$hw$hc ;; *) hw=$hw\\$hc ;; esac ;;
            *) hr=${hr#\"}; break ;;
          esac
        done ;;
      \\*)
        hr=${hr#?} hc=${hr%"${hr#?}"} hr=${hr#?}
        case $hc in "$nl") ;; *) hw=$hw$hc hq=q ;; esac ;;
      *) break ;;
    esac
  done
  cur=$cur$hb${cs%"$hr"} cs=$hr
  # The queue is one word to a line, and shells differ on where such a heredoc ends.
  case $hw in *"$nl"*) refuse "a heredoc's word holds a newline" ;; esac
  [ -z "$hw" ] || hdq=$hdq$hq$hd$hw$nl
}
# heredoc_skip: at a newline, takes the queued heredocs' bodies off the text. <<- ends at the word
# after tabs.
heredoc_skip() {
  while [ -n "$hdq" ]; do
    he=${hdq%%"$nl"*} hdq=${hdq#*"$nl"}
    hq=${he%"${he#?}"} he=${he#?}
    hd=${he%"${he#?}"} he=${he#?}
    hbody=
    while [ -n "$cs" ]; do
      case $cs in *"$nl"*) hl=${cs%%"$nl"*} cs=${cs#*"$nl"} ;; *) hl=$cs cs= ;; esac
      # An unquoted heredoc joins a line that ends in an odd run of backslashes to the next.
      hjd=
      while [ "$hq" = u ] && [ -n "$cs" ]; do
        hj=$hl
        while :; do case $hj in *'\\') hj=${hj%??} ;; *) break ;; esac; done
        case $hj in *'\') ;; *) break ;; esac
        # The join leaves the rest of a longer run, which backtick_open could no longer see.
        case $hl in *'\\') case $hbody$hl in *'`'*) refuse "backslashes before a newline inside backticks cannot be read" ;; esac ;; esac
        hl=${hl%?} hjd=1
        case $cs in *"$nl"*) hl=$hl${cs%%"$nl"*} cs=${cs#*"$nl"} ;; *) hl=$hl$cs cs= ;; esac
      done
      [ "$hd" = - ] && hl=${hl#"${hl%%[!	]*}"}
      if [ "$hl" = "$he" ]; then
        # bash ends the heredoc at a word split this way, and dash does not.
        [ -z "$hjd" ] || refuse "shells differ on where this heredoc ends"
        break
      fi
      hbody=$hbody$hl$nl
    done
    # The next line can give it to a shell.
    [ -z "$aop" ] || echoed=$hbody
    case $shin$hq$hbody in 2*) afar nest as_lang sh "$hbody" ;; 1*) nest as_lang sh "$hbody" ;; u*'$('* | u*'`'*) nest check_cmd "$hbody" ;; esac
  done
}
# sub_start MODE: a substitution or a group begins; MODE (o, d, or O, D for backticks) is the mode to
# return to, and the command so far is set aside. MODE a is arithmetic, $(( or ((: back to o at its
# end, and a << inside it is a shift, not a heredoc. A cd inside it is undone at its end in sh, which
# runs it in a shell of its own, and so is a pushd or popd.
sub_start() {
  stk=$1$cur$soh$stk cur= md=o dstk=$dir$soh$ld$soh$pd$soh$pipe$soh$dstk qstk=$pstk$nl$qstk
  ld=$dir pd=$dir pipe= aop=
}
# sub_end: back to the command around it.
sub_end() {
  top=${stk%%"$soh"*} stk=${stk#*"$soh"}
  [ "$lang" != sh ] || dir=${dstk%%"$soh"*} pstk=${qstk%%"$nl"*} pdir=
  dstk=${dstk#*"$soh"} qstk=${qstk#*"$nl"} aop=
  ld=${dstk%%"$soh"*} dstk=${dstk#*"$soh"}
  pd=${dstk%%"$soh"*} dstk=${dstk#*"$soh"}
  pipe=${dstk%%"$soh"*} dstk=${dstk#*"$soh"}
  cur=${top#?}
  case $top in [oOa]*) md=o ;; *) md=d ;; esac
}

# names_ours WORD: WORD starts with a variable, or is a pattern or a word with a variable in it that
# can come out as git or gh (g?t, gi$x), as a program's name. A program the hook follows with an
# expansion stuck to it (env`:`, bash$x, cd${x}) is refused: what the expansion adds may be nothing.
names_ours() {
  case $1 in '$'*) return 0 ;; '[[' | '[') return 1 ;; esac
  np=${1##*/}
  case $np in
    *'$'*)
      lower "$np"
      nr=$lc np=
      while :; do case $nr in *[\$\(]*) np=$np${nr%%[\$\(]*} nr=${nr#*[\$\(]} ;; *) np=$np$nr; break ;; esac; done
      followed "$np" && refuse "an expansion is part of the program's name: $np"
      case ${lc#*\$} in *[!a-z0-9_]*) ;; *) followed "${lc%%\$*}" && refuse "an expansion is part of the program's name: ${lc%%\$*}" ;; esac
      case $lc in g\$* | gi\$*) return 0 ;; esac
      return 1 ;;
    *[\*\?\[]*) [ "$lang" = sh ] || return 1; case git in $np) return 0 ;; esac; case gh in $np) return 0 ;; esac ;;
  esac
  return 1
}
# followed NAME: a program that the checks below read further than its name.
followed() {
  case $1 in
    git | gh | env | sudo | doas | command | builtin | exec | nohup | time | nice | noglob | timeout | xargs | eval | \
      bash | sh | zsh | dash | ksh | ash | mksh | powershell | pwsh | cmd | cd | chdir | pushd | popd) return 0 ;;
  esac
  return 1
}
# takes_input WORD: WORD holds what xargs -I replaces, here or around the shell this runs in.
takes_input() {
  case $1 in *"${xtok:-$soh}"* | *"${xout:-$soh}"*) return 0 ;; esac
  return 1
}

# check_part TEXT: one simple command, in words. Wrappers (env, sudo, xargs, Start-Process...) are
# taken off to reach the program; the code a shell or eval is given (bash -c, powershell -Command,
# cmd /c, Invoke-Expression...) is checked as commands.
check_part() {
  in_time
  case $commas$1 in 1*,*) nest split_part "$1" ;; esac
  words "$1"
  IFS=$soh
  set -- $rl
  for t; do settings_file "$t" && wrote=1 chg=w; done
  set -- $wl
  IFS=' '
  fromstdin=0 xtok= gopts= copts=
  check_vars "$@"
  check_words "$@"
}
# split_part TEXT: for nest, check_part with commas between the words.
split_part() {
  commas=split
  check_part "$1"
}
# check_words WORDS: check_part's work, on words already split.
check_words() {
  while [ $# -gt 0 ]; do
    case $lang$1 in
      ps\$* | ps\[*\]\$*)
        # PowerShell: $x = <command> runs the command.
        case ${2-} in
          =) shift 2; continue ;;
          =*) w=${2#=}; shift 2; set -- "$w" "$@"; continue ;;
        esac
        case $1 in *=?*) w=${1#*=}; shift; set -- "$w" "$@"; continue ;; *=) shift; continue ;; esac ;;
    esac
    case $1 in
      '') shift; continue ;;
      *=*) shift; continue ;; # NAME=value before a command; env $1X=y too
    esac
    case $1 in '$SHELL' | '$BASH' | '${SHELL}' | '${BASH}') shift; set -- sh "$@" ;; esac
    if names_ours "$1"; then
      # A variable or a pattern names the program: refuse when what follows reads like one of
      # ours, and check what it is given as a shell would be ($SHELL -c '...').
      w=
      for t; do
        case $w in -[Cc] | -[a-z]*c | -[Cc][Oo][Mm][Mm][Aa][Nn][Dd]) nest as_lang "$lang" "$t" ;; esac
        w=$t
        lower "$t"
        case $lc in push | tag | release | merge) refuse "a variable or a pattern ($1) names the program before $lc" ;; esac
      done
      return 0
    fi
    prog "$1"
    case $w in
      then | do | else | elif | if | while | until) shift; continue ;; # a keyword before a command
      env | sudo | doas | command | builtin | exec | nohup | time | nice | noglob | ! | timeout | xargs | \
        eval | iex | invoke-expression | start-process | saps | start)
        [ "$w" = xargs ] && fromstdin=1
        shift
        case $w in
          eval | iex | invoke-expression)
            case "$*" in *'$'*) mentions "$*$cmd" && refuse "$w runs text the hook cannot see: $*" ;; esac ;;
          start-process | saps | start)
            # -ArgumentList 'push origin main' is split as the program will see it.
            t="$*"; IFS=" 	,"; set -- $t; IFS=' ' ;;
        esac
        while [ $# -gt 0 ]; do
          # env -S splits a string into the words it runs.
          case $w$1 in
            env--s*=* | env-S* | env-[iv0]*S* | env--s*)
              case $1 in
                --*=*) t=${1#*=} ;;
                *S?*) t=${1#*S} ;;
                *) t=${2-}; [ $# -gt 1 ] && shift ;;
              esac
              shift
              case $t in *\\*) refuse "env -S takes a string with a backslash, which the hook does not read" ;; esac
              elang=$lang
              use_lang sh
              words "$t"
              use_lang "$elang"
              IFS=$soh
              set -- $wl "$@"
              IFS=' '
              check_vars "$@"
              continue ;;
            # What xargs replaces in the words after it.
            xargs-[!-]*[IJ] | xargs-[IJ])
              xtok=${2-}
              [ -n "$xtok" ] || xtok='{}'
              shift
              [ $# -gt 0 ] && shift
              continue ;;
            xargs-[IJ]?* | xargs-[0rtpxo]*[IJ]?*) xtok=${1#*[IJ]} ;;
            xargs-i | xargs--replace) xtok='{}' ;;
            xargs-i?*) xtok=${1#-i} ;;
            xargs--replace=*) xtok=${1#*=} ;;
          esac
          case $1 in
            -u | -g | -C | -n | -L | -P | -d | -E | -s | -a | -k | -I) shift; [ $# -gt 0 ] && shift ;;
            '' | -*) shift ;;
            *) break ;;
          esac
        done
        [ "$w" = timeout ] && [ $# -gt 0 ] && shift # the duration
        case $w in
          # These run in this shell: a cd in them stays.
          eval) nest as_lang sh "$*"; [ -z "$nd" ] || dir= pdir=; return 0 ;;
          iex | invoke-expression) nest as_lang ps "${*:-$echoed}"; [ -z "$nd" ] || dir= pdir=; return 0 ;;
        esac
        continue ;;
      bash | sh | zsh | dash | ksh | ash | mksh | powershell | pwsh | cmd)
        sh=$w
        shift
        while [ $# -gt 0 ]; do
          lower "$1"
          case $sh:$lc in
            powershell:* | pwsh:* | cmd:* | *:--*) ;;
            # sh's letters can stand together (-euo pipefail, -xs): o takes a word, s reads the input.
            *:[-+]?*)
              case $lc in -*s*) shell_input ;; esac
              case $lc in *o*) [ $# -gt 1 ] && shift ;; esac
              shift
              continue ;;
          esac
          case $sh:$lc in
            powershell:-e | powershell:-ec | powershell:-en* | pwsh:-e | pwsh:-ec | pwsh:-en*)
              refuse "an encoded PowerShell command cannot be read" ;;
            bash:--version | zsh:--version | pwsh:--version | bash:--help | zsh:--help | pwsh:--help) return 0 ;;
            powershell:-f | powershell:-file | pwsh:-f | pwsh:-file) return 0 ;; # a script file: not read
            *:-o | *:--rcfile | *:--init-file | *:-executionpolicy | *:-ex | *:-ep | *:-windowstyle | \
              *:-w | *:-workingdirectory | *:-wd | *:-outputformat | *:-of | *:-inputformat | *:-if | \
              *:-configurationname)
              shift; [ $# -gt 0 ] && shift ;;
            *: | *:-* | *:/?) shift ;; # cmd's /c, /k, /s
            *) break ;;
          esac
        done
        stdin_file "${1-}" && { shift; shell_input "$*"; return 0; }
        [ $# -gt 0 ] || { shell_input; return 0; }
        case $lc in
          *[\ \	\;\&\|$nl]*) ;;
          *.sh | *.bash | *.ps1 | *.bat | *.cmd) return 0 ;; # a script file: not read
        esac
        case $sh in
          powershell | pwsh) nest as_lang ps "$*" ;;
          cmd) nest as_cmd "$*" ;;
          *) nest as_lang sh "$*" ;;
        esac
        return 0 ;;
    esac
    break
  done
  [ $# -gt 0 ] || return 0
  case $w in
    git) shift; check_git "$@"; return ;;
    gh) shift; check_gh "$@"; return ;;
    pushd | push-location)
      shift
      pdir=
      # One stack is one line in qstk.
      case $dir in *"$nl"*) pstk=$soh$pstk ;; *) pstk=$dir$soh$pstk ;; esac
      case ${1-} in '' | [-+]*) dir= ;; *) change_dir "$@" ;; esac
      return ;;
    popd | pop-location)
      # Without a pushd in this command, or with an argument, the hook cannot know the directory.
      [ $# -eq 1 ] || pstk=
      if [ -n "$pstk" ]; then dir=${pstk%%"$soh"*} pstk=${pstk#*"$soh"}; else dir=; fi
      pdir=
      return ;;
    cd | chdir | set-location | sl) shift; change_dir "$@"; return ;;
    source | .) stdin_file "${2-}" && { shift 2; shell_input "$*"; return 0; } ;;
    ssh)
      # ssh [options] host [options] [command]: without a command, a shell there reads the input.
      hn=0
      while [ "$#$hn" != 11 ]; do
        shift
        case ${1-} in
          -?*)
            t=${1#-}
            while :; do
              case $t in
                '') break ;;
                [BbcDEeFIiJLlmOopPQRSWw]) [ $# -gt 1 ] && shift; break ;;
                [BbcDEeFIiJLlmOopPQRSWw]*) break ;;
              esac
              t=${t#?}
            done ;;
          '') [ $# -gt 0 ] || return 0 ;;
          *) [ "$hn" = 0 ] || { afar nest as_lang sh "$*"; return 0; }; hn=1 ;;
        esac
      done
      afar shell_input
      return 0 ;;
  esac
  # PowerShell prints a string that stands alone.
  case $lang$#$pipe in ps1) echoed=$1 ;; esac
  git_files "$w" "$@"
  case $w in echo | printf | write-output) t=$1; shift; echoed="$*"; set -- "$t" "$@" ;; esac
  case $w in find) gr= ;; man | which | where | whereis | for | case | select | in | read | write-host | get-command | gcm) gr=1 ;; esac
  # git or gh further on is the program, by its path (& "C:\Program Files\Git\cmd\git.exe" push), or by
  # its name unless this program only reads or prints its words (flock x git push, find -exec).
  while [ $# -gt 0 ]; do
    case $1 in
      */[Gg][Ii][Tt] | */[Gg][Ii][Tt].[Ee][Xx][Ee] | *\\[Gg][Ii][Tt] | *\\[Gg][Ii][Tt].[Ee][Xx][Ee])
        shift; check_git "$@"; return ;;
      */[Gg][Hh] | */[Gg][Hh].[Ee][Xx][Ee] | *\\[Gg][Hh] | *\\[Gg][Hh].[Ee][Xx][Ee])
        shift; check_gh "$@"; return ;;
    esac
    # A shell there is one with an option, a command or nothing after it (wsl bash -x, ssh h sh).
    [ -n "$gr" ] || case $1 in
      git | git.exe | gh | gh.exe) check_words "$@"; return ;;
      bash | sh | zsh | dash | ksh | bash.exe | */bash | */sh | */zsh | */dash | */ksh | */bash.exe | *\\bash.exe)
        case ${2-} in '' | [-+]* | *[\ \	$nl]*) check_words "$@"; return ;; esac ;;
      pwsh | powershell | pwsh.exe | powershell.exe | */pwsh | */pwsh.exe | */powershell.exe | *\\pwsh.exe | *\\powershell.exe)
        case ${2-} in -*) check_words "$@"; return ;; esac ;;
    esac
    shift
  done
}

# settings_file PATH: one of git's own files that can move a push.
settings_file() {
  case $1 in
    *.gitconfig | *.git[/\\]config | *.git[/\\]config.worktree | *[/\\]gitconfig | *.config[/\\]git[/\\]config | \
      *.git[/\\][Hh][Ee][Aa][Dd] | *.git[/\\]remotes[/\\]* | *.git[/\\]branches[/\\]*) return 0 ;;
  esac
  return 1
}
# stdin_file NAME: NAME is the standard input.
stdin_file() {
  case $1 in /dev/stdin | /dev/fd/0 | /proc/self/fd/0) return 0 ;; esac
  return 1
}
# shell_input: a shell without a command reads it: from what echo or printf gives it through a pipe,
# checked here, or from this line's heredoc, which heredoc_skip then checks.
shell_input() {
  shin=1
  # A here-string is a word after the shell.
  [ -z "${1-}" ] || nest as_lang sh "$1"
  [ -n "$echoed" ] || return 0
  hbody= hl=$echoed echoed=
  while :; do case $hl in *'\n'*) hbody=$hbody${hl%%'\n'*}$nl hl=${hl#*'\n'} ;; *) break ;; esac; done
  nest as_lang sh "$hbody$hl"
}
# git_files PROGRAM WORDS: a program that names one of git's own settings files writes it, unless it is
# one that only reads.
git_files() {
  gr=1
  case $1 in
    awk | gawk | mawk) for t; do case $t in inplace | -iinplace | --include=inplace) gr= ;; esac; done ;;
    cat | type | get-content | gc | less | more | head | tail | grep | egrep | rg | select-string | sls | ls | dir | \
      stat | wc | diff | cmp | sort | cut | jq | test | '[' | '[[' | file | find | echo | printf | write-output | \
      bat | md5sum | sha256sum | test-path | realpath | readlink) ;;
    sed) for t; do case $t in -i* | -[!-]*i* | --in-place*) gr= ;; esac; done ;;
    *) gr= ;;
  esac
  shift
  for t; do
    [ -z "$gr" ] || return 0
    settings_file "$t" && wrote=1 chg=w
    # Code given to an interpreter names the file inside a word: python -c "open('.git/config', 'a')".
    case $t in
      *.gitconfig[!A-Za-z0-9._/-]* | *.git[/\\]config[!A-Za-z0-9._/-]* | *.config[/\\]git[/\\]config[!A-Za-z0-9._/-]* | \
        *.git[/\\][Hh][Ee][Aa][Dd][!A-Za-z0-9._/-]* | *.git[/\\]remotes[/\\]* | *.git[/\\]branches[/\\]*)
        wrote=1 chg=w ;;
    esac
  done
}

# change_dir ARGS: follow cd, so a later bare git push is resolved where it runs.
change_dir() {
  while [ $# -gt 0 ]; do case $1 in -) break ;; '' | -*) shift ;; *) break ;; esac; done
  t=$dir
  case ${1-} in
    '') dir=$HOME ;;
    -) dir=$pdir ;;
    /* | [A-Za-z]:* | \\*) dir=$1 ;;
    '~' | '~/'* | '~\'*) dir=$HOME${1#\~} ;;
    *) [ -n "$dir" ] && dir=$dir/$1 ;;
  esac
  pdir=$t
}

# input_names PROGRAM: refuses xargs PROGRAM, which takes its command from the input.
input_names() {
  [ "$fromstdin$xtok" != 1 ] || refuse "xargs names the $1 command"
}
check_git() {
  while [ $# -gt 0 ]; do
    case $1 in
      --config-env | --config-env=*) refuse "git --config-env takes configuration from a variable the hook cannot read" ;;
      -C | -c | --git-dir | --work-tree | --namespace | --attr-source)
        [ $# -ge 2 ] || return 0
        gopts=$gopts$1$soh$2$soh
        [ "$1" = -c ] && { copts=$copts$1$soh$2$soh; check_value "${2%%=*}" "${2#*=}"; }
        shift 2 ;;
      --*=* | --bare) gopts=$gopts$1$soh; shift ;;
      '' | -*) shift ;;
      *) break ;;
    esac
  done
  [ $# -gt 0 ] || { input_names git; return 0; }
  takes_input "$1" && refuse "xargs names the git command"
  lower "$1"
  sub=$lc
  shift
  case $sub in
    *'$'* | *%*) refuse "a variable names the git command" ;;
    push) check_push "$@" ;;
    tag) refuse "git tag: tags are the owner's" ;;
    config) check_config "$@" ;;
    remote) check_remote "$@" ;;
    checkout | switch | symbolic-ref) check_move "$sub" "$@" ;;
    branch) check_track "$sub" "$@"; check_move "$sub" "$@" ;;
    fetch | pull | worktree) check_track "$sub" "$@" ;;
    rebase | bisect | submodule) check_runs "$sub" "$@" ;;
    # Built-in commands: git never lets an alias replace one. Those that some gits lack (gui,
    # send-email, refs) or let an alias replace (whatchanged) are not here.
    add | am | annotate | apply | archive | blame | bundle | cat-file | check-attr | \
      check-ignore | check-mailmap | check-ref-format | checkout-index | cherry | cherry-pick | clean | \
      clone | column | commit | commit-graph | commit-tree | count-objects | credential | describe | \
      diff | diff-files | diff-index | diff-tree | difftool | fast-export | fast-import | fetch-pack | \
      fmt-merge-msg | for-each-ref | format-patch | fsck | gc | grep | \
      hash-object | help | index-pack | init | interpret-trailers | log | ls-files | ls-remote | \
      ls-tree | mailinfo | mailsplit | maintenance | merge | merge-base | merge-file | merge-index | merge-tree | \
      mergetool | mktree | multi-pack-index | mv | name-rev | notes | pack-objects | pack-refs | patch-id | prune | \
      prune-packed | range-diff | read-tree | reflog | repack | replace | \
      rerere | reset | restore | rev-list | rev-parse | revert | rm | shortlog | show | show-branch | \
      show-index | show-ref | sparse-checkout | stage | stash | status | stripspace | unpack-file | \
      unpack-objects | update-index | update-ref | update-server-info | var | verify-commit | verify-pack | \
      verify-tag | version | write-tree) ;;
    *) check_alias "$sub" "$@" ;;
  esac
}

# check_config ARGS: git config, when it writes. The guard reads git's settings before the command
# runs, so a push after a write is refused, unless the key is one that cannot move it. A value
# that git may run is checked as commands.
check_config() {
  ck= cval= cn=0 cact=
  while [ $# -gt 0 ]; do
    t=$1
    shift
    case $cn$t in
      ?--get* | ?--list | ?-l | ?--show* | 0get | 0list) return 0 ;;
      ?--edit | ?-e | 0edit | ?--unset* | ?--add | ?--replace-all | ?--re* | 0set | 0unset | 0remove-section | 0rename-section)
        cact=1 ;;
      ?-f | ?--file | ?--type | ?--default | ?--comment | ?--value | ?--url) [ $# -gt 0 ] && shift ;;
      ? | ?-*) ;;
      *)
        cn=$((cn + 1))
        case $cn in 1) ck=$t ;; 2) cval=$t ;; esac ;;
    esac
  done
  [ -n "$cact" ] || [ "$cn" -ge 2 ] || return 0
  check_value "$ck" "$cval"
  lower "$ck"
  case $lc in
    user.name | user.email | user.signingkey | commit.gpgsign | commit.template | pull.rebase | pull.ff | \
      init.defaultbranch | fetch.prune | rerere.enabled | color.* | core.autocrlf | core.eol | core.longpaths | \
      core.filemode | core.ignorecase) ;;
    *) wrote=1 chg=w ;;
  esac
}
# check_remote ARGS: git remote add --mirror and git remote rename write settings a push follows.
check_remote() {
  while [ $# -gt 0 ]; do
    case $1 in rename | --m*) wrote=1 chg=w ;; esac
    shift
  done
}
# check_track SUB ARGS: notes a command that can write a branch's upstream, which decides where a push
# under push.default=upstream goes; check_upstream reads it.
check_track() {
  ts=$1
  shift
  for t; do
    case $ts$t in
      branch-[!-]*[ucCft]* | branch-[ucCft]* | branch--se* | branch--tr* | branch--forc* | branch--cop* | fetch--set* | pull--set* | worktreeadd)
        track=1 ;;
    esac
  done
}
# check_move SUB ARGS: adds to moved the branch git checkout, switch, branch -m or symbolic-ref HEAD
# leaves checked out, or to ? when that cannot be told. The push after it may run from there, or
# from the branch of now if the command failed, so both are checked; of several, the last one counts.
check_move() {
  ms=$1 mb= mt=
  shift
  case $ms in
    branch)
      for t; do
        case $t in -m | -M | --move) mt=1 ;; -*) ;; *) mb=$t ;; esac
      done
      [ -n "$mt" ] || return 0 ;;
    symbolic-ref)
      mt=
      for t; do case $t in -*) ;; HEAD) mt=1 ;; *) [ -n "$mt" ] && mb=$t ;; esac; done ;;
    *)
      while [ $# -gt 0 ]; do
        case $1 in
          --create=* | --force-create=* | --orphan=*) mb=${1#*=}; break ;;
          -[bBcC] | -[!-]*[bBcC] | --create | --force-create | --orphan) mb=${2-?}; break ;;
          -[bBcC]?*) mb=${1#-?}; break ;;
          -d | --detach | -) mb='?'; break ;;
          -t | --track*) mt=1; shift ;;
          --) [ "$ms" = switch ] || return 0; shift ;;
          '' | -*) shift ;;
          *)
            # git checkout main -- file takes the file and stays on the branch.
            case $#$ms${2-} in
              2checkout-- | 1checkout | *checkout-[!-]* | *checkout--?* | *switch*) ;;
              *) return 0 ;;
            esac
            mb=$1
            [ -z "$mt" ] || mb=${mb#*/}
            break ;;
        esac
      done ;;
  esac
  [ -n "$mb" ] || return 0
  case $mb in *'$'* | *%* | *'@{'*) mb='?' ;; esac
  lower "${mb#refs/heads/}"
  moved=$(git_in_dir rev-parse --absolute-git-dir)$soh$lc$nl$moved
  [ "$chg" = w ] || chg=m
}
# last_move: sets mb to the branch an earlier part of the command left checked out in this
# repository, or to nothing. moved is a line for each move, newest first; one without a repository
# counts for all.
last_move() {
  mb=
  [ -n "$moved" ] || return 0
  mr=$(git_in_dir rev-parse --absolute-git-dir)
  ml=$moved
  while [ -n "$ml" ]; do
    mt=${ml%%"$nl"*} ml=${ml#*"$nl"}
    case $mt in
      "$soh"* | "$mr$soh"*) mb=${mt#*"$soh"}; return 0 ;;
      *) [ -n "$mr" ] || { mb=${mt#*"$soh"}; return 0; } ;;
    esac
  done
}
# moved_main WHAT: refuses a push of the checked-out branch once an earlier part of the command may
# have checked out main.
moved_main() {
  last_move
  case $mb in
    main) refuse "the command checks out main before $1" ;;
    '?') refuse "the command changes the branch before $1 in a way the hook cannot follow: name the branch" ;;
  esac
}
# check_runs SUB ARGS: what git rebase --exec, git bisect run and git submodule foreach run.
check_runs() {
  rs=$1
  shift
  while [ $# -gt 0 ]; do
    case $rs$1 in
      rebase-x | rebase--ex*[!=]) case $1 in *=*) nest as_lang sh "${1#*=}" ;; *) nest as_lang sh "${2-}" ;; esac ;;
      rebase-x?*) nest as_lang sh "${1#-x}" ;;
      bisectrun) shift; nest as_lang sh "$*"; return 0 ;;
      submoduleforeach)
        shift
        while [ $# -gt 0 ]; do case $1 in -*) shift ;; *) break ;; esac; done
        nest as_lang sh "$*"
        return 0 ;;
    esac
    shift
  done
}

# check_alias NAME ARGS: a git alias is checked as what it expands to.
check_alias() {
  a=$(git_in_dir config --get "alias.$1")
  case $? in
    0 | 1) ;;
    *)
      # A directory the hook cannot read: the user's own file and the command's -c still count.
      a=$(dir=/ gopts=$copts; git_in_dir config --get "alias.$1")
      case $? in 0 | 1) ;; *) refuse "cannot read git's aliases, and git $1 may be one" ;; esac ;;
  esac
  if [ -z "$a" ]; then
    [ -z "$wrote" ] || [ "$1" = lfs ] ||
      refuse "the command changes git's settings, so git $1 may be an alias the hook cannot see: run them separately"
    return 0
  fi
  shift
  depth=$((depth + 1))
  [ "$depth" -le 5 ] || refuse "git aliases nest too deep to read"
  case $a in
    '!'*) check_env "${a#!} $*"; nest as_lang sh "${a#!} $*" ;;
    *) alias_words "$a" "$@" ;;
  esac
  depth=$((depth - 1))
}
# alias_words EXPANSION ARGS: a git alias that is a git command, here and not in a subshell, so that
# the branch it checks out is known.
alias_words() {
  a=$1
  shift
  IFS=' 	'
  set -- $a "$@"
  IFS=' '
  check_git "$@"
}

check_push() {
  [ "$fromstdin" = 1 ] && refuse "git push under xargs takes arguments the hook cannot see"
  [ -z "$wrote" ] || refuse "the command changes git's settings before this git push: run them as separate commands"
  remote= haveremote= nrefs=0 delete= endopts= repo= nofollow=
  while [ $# -gt 0 ]; do
    t=$1
    shift
    case $t in
      '') continue ;;
      *'$'* | *%*) refuse "a variable in git push ($t) hides the destination" ;;
      *'^{}'*) ;;
      *'{}'*) refuse "git push takes an argument ($t) the hook cannot see" ;;
    esac
    takes_input "$t" && refuse "git push takes an argument ($t) the hook cannot see"
    if [ -z "$endopts" ]; then
      case $t in
        --) endopts=1; continue ;;
        --*)
          # git takes any unambiguous prefix of a long option.
          o=${t%%=*}
          case --no-follow-tags in "$o"*) [ ${#o} -ge 8 ] && { nofollow=1; continue; } ;; esac
          for n in --force --force-with-lease --force-if-includes; do
            case $n in "$o"*) refuse "a force push ($t)" ;; esac
          done
          for n in --mirror --all --branches --tags --follow-tags; do
            case $n in "$o"*) refuse "git push $t pushes main or tags" ;; esac
          done
          # --repo names the remote only when no repository follows: git takes the word after the
          # options first.
          case --repo in "$o"*) if [ ${#o} -ge 5 ]; then
            case $t in *=*) remote=${t#*=} ;; *) remote=${1-}; [ $# -gt 0 ] && shift ;; esac
          fi; continue ;; esac
          case --delete in "$o"*) [ ${#o} -ge 4 ] && delete=1; continue ;; esac
          case $t in *=*) continue ;; esac
          for n in --receive-pack --exec --push-option --recurse-submodules; do
            case $n in "$o"*) [ ${#o} -ge 4 ] && [ $# -gt 0 ] && shift; continue 2 ;; esac
          done
          continue ;;
        -?*)
          c=${t#-}
          case $c in *f*) refuse "a force push ($t)" ;; esac
          case $c in *d*) delete=1 ;; esac
          case $c in *o) [ $# -gt 0 ] && shift ;; esac # -o takes a value
          continue ;;
      esac
    fi
    if [ -z "$haveremote" ]; then
      haveremote=1 remote=$t
      continue
    fi
    nrefs=$((nrefs + 1))
    check_refspec "$t"
  done
  # A file in the repository's remotes/ or branches/ folder, git's older form of a remote, can
  # name its own push destinations.
  lp=$(git_in_dir rev-parse --path-format=absolute --git-path remotes --git-path branches) ||
    refuse "cannot read the repository this git push runs in"
  oifs=$IFS IFS=$nl
  for f in $lp; do
    case $f in /* | [A-Za-z]:*) ;; *) f=$dir/$f ;; esac
    # Globbing only here, where the folder is quoted: a [ or * in its path stays literal.
    set +f
    for e in "$f"/* "$f"/.[!.]* "$f"/..?*; do
      [ -e "$e" ] && refuse "$f holds a remote of git's older form, which can decide where git push goes"
    done
    set -f
  done
  IFS=$oifs
  # push.followTags (from the repository, the user or `git -c`) pushes tags without a flag.
  if [ -z "$nofollow" ] && cfg_get --type=bool --get push.followTags && [ "$cv" = true ]; then
    refuse "push.followTags is on, so this git push also pushes tags"
  fi
  [ "$nrefs" -gt 0 ] || [ -n "$delete" ] || check_bare
}

# check_refspec REFSPEC: [+]<src>[:<dst>], or :<dst> to delete.
check_refspec() {
  r=$1
  case $r in
    +*) refuse "a force push ($r)" ;;
    *'*'*) refuse "a wildcard refspec ($r) can reach main or tags" ;;
  esac
  lower "$r"
  [ "$lc" = tag ] && refuse "git push ... tag <name> pushes a tag"
  [ -n "$repo" ] || git_in_dir rev-parse --git-dir >/dev/null ||
    refuse "cannot read the repository this git push runs in"
  repo=1
  if [ -n "$delete" ]; then
    check_deletion "$r"
    return
  fi
  case $r in
    :) refuse "git push <remote> : pushes every matching branch, main too" ;;
    :*) check_deletion "${r#:}"; return ;;
    *:*) src=${r%%:*} dst=${r#*:} ;;
    *) src=$r dst= ;;
  esac
  if [ -z "$dst" ]; then
    # A source-only refspec goes where a matching remote.<name>.push mapping says.
    cfg_get --get-all "remote.$remote.push" &&
      refuse "remote.$remote.push decides where git push $r goes: name the destination (src:dst)"
    lower "$src"
    case $lc in
      head | @) moved_main "git push $r"; src=$(current_branch) || refuse "cannot tell which branch HEAD is in git push $r" ;;
    esac
  fi
  full=$(git_in_dir rev-parse --symbolic-full-name "$src")
  lower "$src $full"
  case $lc in *refs/tags/*) refuse "git push $r pushes a tag" ;; esac
  # For a name that is nothing here yet, git prints the name itself.
  [ -n "$dst" ] || case $full in refs/heads/?*) check_upstream "${full#refs/heads/}" "$r" ;; refs/*) ;; *) check_upstream '' "$r" ;; esac
  # Without a destination, git pushes to the source's own full name.
  [ -n "$dst" ] || dst=${full:-$src}
  check_dst "$dst" "$r"
}
# check_upstream BRANCH REFSPEC: under push.default=upstream (or tracking), a branch pushed without a
# destination goes to the branch it merges from. BRANCH is empty when the repository has no such
# branch yet; an upstream that the command itself sets, by making or checking out a branch, is not
# to be seen here.
check_upstream() {
  cfg_get --get push.default
  lower "$cv"
  case $lc in upstream | tracking) ;; *) return 0 ;; esac
  last_move
  [ -n "$1" ] && [ -z "$mb$track" ] ||
    refuse "push.default=upstream decides where git push $2 goes: push before the command changes the branch or its upstream, or name the destination (src:dst)"
  cfg_get --get-all "branch.$1.merge"
  oifs=$IFS IFS=$nl
  for m in $cv; do check_dst "$m" "$2"; done
  IFS=$oifs
}
# check_dst REF REFSPEC: git reads a destination without refs/ as refs/<dst> first, so heads/main is
# main and tags/x a tag; a bare name that the remote holds as a tag goes to that tag.
check_dst() {
  lower "$1"
  cd=${lc#refs/}
  case ${cd#heads/} in main) refuse "git push $2 reaches main" ;; esac
  case $cd in tags/*) refuse "git push $2 writes a tag" ;; esac
  case $lc in
    refs/*) ;;
    *) git_in_dir show-ref --verify --quiet "refs/tags/$1" && refuse "git push $2 names the tag $1" ;;
  esac
  return 0
}
# check_deletion REF: deleting is let through only for a branch the remote is known to have, by its
# full name: with a short one git deletes a tag of that name once the branch is gone there.
check_deletion() {
  check_dst "$1" ":$1"
  case $1 in refs/heads/?*) ;; *) refuse "a short name ($1) can delete a tag: write refs/heads/${1#heads/}" ;; esac
  case $remote in '' | */* | *:* | *\\*) refuse "cannot tell what deleting $1 on $remote removes" ;; esac
  git_in_dir show-ref --verify --quiet "refs/remotes/$remote/${1#refs/heads/}" ||
    refuse "deleting $1: it is not a known branch of $remote"
}

# check_bare: a git push without a refspec goes where git's configuration says; ask git.
check_bare() {
  moved_main "a bare git push"
  # The full name: git shortens it to heads/<branch> when a tag or a remote has the same name.
  b=$(git_in_dir rev-parse --symbolic-full-name HEAD)
  case $b in refs/heads/?*) b=${b#refs/heads/} ;; *) refuse "a bare git push from a detached or unreadable HEAD" ;; esac
  lower "$b"
  [ "$lc" = main ] && refuse "git push from main pushes main"
  cfg_get --get-regexp '^push\.default$|^remote\..*\.push$'
  lower "$cv"
  case "$nl$lc$nl" in *"${nl}push.default matching$nl"*) refuse "push.default=matching pushes main too" ;; esac
  case $lc in *.push\ *) refuse "a remote.<name>.push setting decides what a bare git push sends" ;; esac
  # git reads a valueless key, yes, on and any non-zero number as true: let it normalise them,
  # and refuse when it cannot.
  if cfg_get --get-regexp '^remote\..*\.mirror$'; then
    cfg_get --type=bool --get-regexp '^remote\..*\.mirror$'
    case "$nl$cv$nl" in *" true$nl"*) refuse "a mirror remote pushes every ref" ;; esac
  fi
  # @{push} is unset when the upstream is a short name (main) or has no copy under refs/remotes.
  check_upstream "$b" "from $b"
  p=$(git_in_dir rev-parse --abbrev-ref --symbolic-full-name '@{push}') || return 0
  lower "$p"
  case $lc in */main) refuse "git push from $b goes to $p" ;; esac
  return 0
}

check_gh() {
  while [ $# -gt 0 ]; do
    case $1 in
      -R | --repo) shift; [ $# -gt 0 ] && shift ;;
      '' | -*) shift ;;
      *) break ;;
    esac
  done
  [ $# -gt 0 ] || { input_names gh; return 0; }
  takes_input "$1" && refuse "xargs names the gh command"
  lower "$1"
  sub=$lc
  shift
  case $sub in
    *'$'* | *%*) refuse "a variable names the gh command" ;;
    release) refuse "gh release: releases are the owner's" ;;
    pr)
      while [ $# -gt 0 ]; do
        case $1 in -R | --repo) shift; [ $# -gt 0 ] && shift ;; '' | -*) shift ;; *) break ;; esac
      done
      lower "${1-}"
      case $lc in
        *'$'* | *%*) refuse "a variable names the gh pr command" ;;
        merge) ;;
        *) gh_alias pr "$@"; return ;;
      esac
      [ "$fromstdin" = 1 ] && refuse "gh pr merge under xargs takes arguments the hook cannot see"
      while [ $# -gt 0 ]; do
        t=$1
        shift
        takes_input "$t" && refuse "gh pr merge under xargs takes arguments the hook cannot see"
        case $t in
          --auto | --auto=* | --admin | --admin=*) refuse "gh pr merge $t: merge through the PR by hand" ;;
          # The next word is this option's value, whatever it looks like.
          -[AbFtR] | --author-email | --body | --body-file | --match-head-commit | --repo | --subject)
            [ $# -gt 0 ] && shift ;;
          -[AbFtR]?*) ;;
          -\$* | --*\$* | \$*--a*)
            # A variable in an option's name, not in its value (--match-head-commit=$SHA).
            case ${t%%=*} in *\$*) refuse "a variable hides an option of gh pr merge: ${t%%=*}" ;; esac ;;
        esac
      done ;;
    api) check_api "$@" ;;
    alias) check_gh_alias "$@" ;;
    browse | completion | config | copilot | help | search | status | version) ;;
    *) gh_alias "$sub" "$@" ;;
  esac
}
# check_gh_alias ARGS: gh alias set checks what the alias will run; after it, or after an import,
# an unknown gh command in the same text cannot be read.
check_gh_alias() {
  lower "${1-}"
  case $lc in set | import) shift ;; *) return 0 ;; esac
  ghwrote=1 an=0 ash= ax=
  [ "$lc" = set ] || return 0
  for t; do
    case $t in
      -s | --shell) ash='!' ;;
      -?*) ;;
      *) an=$((an + 1)); [ "$an" = 2 ] && ax=$t ;;
    esac
  done
  gh_expand "$ash$ax"
}
# gh_alias CMD ARGS: a gh alias is checked as what it expands to. Its name is one word, or two below
# a command of gh's (pr ship); gh lets none replace a command of its own, so those are not looked up.
gh_alias() {
  an=$1
  shift
  case $an in
    attestation | auth | cache | codespace | extension | gist | gpg-key | issue | label | org | pr | project | \
      repo | ruleset | run | secret | ssh-key | variable | workflow)
      case ${1-} in
        '' | -* | add | archive | cancel | check | checkout | checks | clone | close | code | comment | cp | create | \
          delete | deploy-key | develop | diff | disable | download | edit | enable | exec | field-* | fork | \
          gitignore | import | install | item-* | license | link | list | lock | login | logout | ls | mark-template | \
          pin | ports | ready | refresh | reopen | remove | rename | rerun | review | revert | search | set | \
          set-default | setup-git | ssh | status | stop | switch | sync | token | transfer | unarchive | unlink | \
          unlock | unpin | update-branch | upgrade | verify | view | watch) return 0 ;;
      esac
      [ "$an" = run ] && return 0
      an="$an $1"
      shift ;;
  esac
  [ -z "${ghwrote-}" ] || refuse "gh $an may be an alias this command sets, which the hook cannot see: run them separately"
  al=$(gh alias list 2>/dev/null)
  case $? in
    0 | 127) ;; # 127: no gh, so nothing runs
    *) refuse "cannot read gh's aliases, and gh $an may be one" ;;
  esac
  oifs=$IFS IFS=$nl
  for t in $al; do
    IFS=$oifs
    ak=${t%%: *} ax=${t#*: }
    case $ak in \'*\' | \"*\") ak=${ak#?} ak=${ak%?} ;; esac
    [ "$ak" = "$an" ] || continue
    case $ax in
      \'*\') ax=${ax#?} ax=${ax%?}; yaml_text "''" ;;
      \"*\")
        ax=${ax#?} ax=${ax%?}
        case $ax in *\\[!\"\\]*) refuse "the gh alias $an holds an escape the hook does not read" ;; esac
        yaml_text '\"'
        yaml_text '\\' ;;
      [\|\>]*) refuse "the gh alias $an has several lines, which the hook does not read" ;;
    esac
    depth=$((depth + 1))
    [ "$depth" -le 5 ] || refuse "gh aliases nest too deep to read"
    gh_expand "$ax" "$@"
    depth=$((depth - 1))
    return 0
  done
  IFS=$oifs
}
# yaml_text PAIR: ax with each PAIR, two characters that stand for the second, made one.
yaml_text() {
  ay=
  while :; do case $ax in *"$1"*) ay=$ay${ax%%"$1"*}${1#?} ax=${ax#*"$1"} ;; *) break ;; esac; done
  ax=$ay$ax
}
# gh_expand EXPANSION ARGS: checks a gh alias: a ! starts sh commands, anything else a gh command.
gh_expand() {
  ax=$1
  shift
  case $ax in
    '!'*) check_env "${ax#!} $*"; nest as_lang sh "${ax#!} $*" ;;
    *) nest gh_words "$ax" "$@" ;;
  esac
}
gh_words() {
  use_lang sh
  words "$1"
  shift
  IFS=$soh
  set -- $wl "$@"
  IFS=' '
  check_gh "$@"
}

# api_seen ENDPOINT: what xargs fills in comes after the part of a repository that ENDPOINT names
# (repos/o/r/actions/...), and that part is neither git nor releases.
api_seen() {
  case $1 in *..*) return 1 ;; esac
  # What stands before the text it replaces.
  xr=$1 xh=
  [ -z "$xtok" ] || xr=${xr%%"$xtok"*}
  [ -z "$xout" ] || xr=${xr%%"$xout"*}
  for xn in 1 2 3 4; do
    case $xr in */*) ;; *) return 1 ;; esac
    xh=$xh/${xr%%/*} xr=${xr#*/}
  done
  lower "$xh"
  case $lc in
    /repos/?*/?*/git | /repos/?*/?*/releases | *'$'* | *%*) return 1 ;;
    /repos/?*/?*/[a-z]*) return 0 ;;
  esac
  return 1
}
# spells_query: the command text holds a GraphQL query: query or mutation with what may follow it, or
# an anonymous { where an assignment, a here-string or a heredoc starts. Blanks are squeezed, the
# value of a joined --jq= or --template= does not count, and neither does JSON ({").
spells_query() {
  sc=$cmd
  for so in --jq= -q= --template= -t=; do
    while :; do case $sc in *" $so"?*) sc=${sc%%" $so"*}\ ${sc#*" $so"?} ;; *) break ;; esac; done
  done
  si=$IFS IFS=' 	'$nl
  set -- $sc
  IFS=' '
  sc=$*
  IFS=$si
  case $sc in
    *query'{'* | *query'('* | *query\ [A-Za-z_\{\(]*'{'* | \
      *mutation'{'* | *mutation'('* | *mutation\ [A-Za-z_\{\(]*'{'* | \
      *=[\'\"]'{'[!\"]* | *=[\'\"]\ '{'* | *=\ [\'\"]'{'[!\"]* | *=\ [\'\"]\ '{'* | *@[\'\"]\ '{'* | \
      *'<<'*[A-Za-z_\'\"]\ '{'[!\"]*) return 0 ;;
  esac
  return 1
}
# check_api ARGS: a call that writes (-X/--method other than GET, or fields, which make it a POST)
# on a release, a git ref, a merge, a file's content, a branch or a ruleset, or on an endpoint the hook
# cannot see, is refused. The endpoint is the
# first argument that is not an option or an option's value.
check_api() {
  case "$*" in
    *[Gg][Rr][Aa][Pp][Hh][Qq][Ll]*)
      # A query in a variable or a substitution can stand elsewhere in the command.
      case "$*" in *'$'*) gq="$*$cmd" ;; *) gq="$*" ;; esac
      case $gq in
        *createRef* | *updateRef* | *deleteRef* | *createCommitOnBranch* | *AutoMerge* | *mergeBranch* | \
          *mergePullRequest* | *enqueuePullRequest* | *[ae]teBranchProtectionRule* | *[ae]teRepositoryRuleset*)
          refuse "gh api graphql with a call that writes a ref, merges, or changes what guards a branch" ;;
      esac ;;
  esac
  case " $*" in *' --input'* | *query=@*) gfile=1 ;; *) gfile= ;; esac
  method= fields= ep= target= hidden=
  while [ $# -gt 0 ]; do
    t=$1
    shift
    # -i takes no value, so gh reads -iXPOST as -i -XPOST.
    while :; do case $t in -i?*) t=-${t#-i} ;; *) break ;; esac; done
    case $t in
      -[fF] | --field | --raw-field) fv=${1-} ;;
      -[fF]*) fv=${t#-?} fv=${fv#=} ;;
      --field=* | --raw-field=*) fv=${t#*=} ;;
      *) fv= ;;
    esac
    # A query whose start cannot be seen counts as one from a file, unless the command spells one.
    case $fv in
      '$'* | %* | query=%*) spells_query || gfile=1 ;;
      query=*'$'*) case ${fv%%'$'*} in *[\{\(]*) ;; *) spells_query || gfile=1 ;; esac ;;
      query=*) [ -z "$xtok" ] || case $fv in
        *"$xtok"*) case ${fv%%"$xtok"*} in *[\{\(]*) ;; *) gfile=1 ;; esac ;;
      esac ;;
    esac
    case $t in
      -X | --method) method=${1-}; [ $# -gt 0 ] && shift ;;
      -X*) method=${t#-X} method=${method#=} ;;
      --method=*) method=${t#*=} ;;
      -f | -F | --field | --raw-field | --input) fields=1; [ $# -gt 0 ] && shift ;;
      -f* | -F* | --field=* | --raw-field=* | --input=*) fields=1 ;;
      -H | --header | -q | --jq | -t | --template | -p | --preview | --hostname | --cache)
        [ $# -gt 0 ] && shift ;;
      -*) ;;
      *) [ -n "$ep" ] || ep=$t ;;
    esac
  done
  case $ep in *'$'* | *%*) hidden=1 ;; esac
  lower "$ep"
  gq=${lc%%[?#]*}
  case ${gq%/}$gfile in
    graphql1 | */graphql1) refuse "gh api graphql with a query the hook does not see: write it in the command" ;;
  esac
  case ${gq%/} in
    *releases* | *git/refs* | */pulls/*/merge | */merges | */merge-upstream | */contents/* | */branches/* | */rulesets*) target=1 ;;
  esac
  lower "$method"
  m=$lc
  if [ -z "$m" ]; then
    if [ -n "$fields" ]; then m=post; else m=get; fi
  fi
  # Words that xargs adds can still make it a write.
  case $m$fromstdin$xtok in get1 | head1) ;; get* | head*) return 0 ;; esac
  if takes_input "$ep"; then
    api_seen "${ep#/}" || refuse "gh api $m under xargs takes an endpoint the hook cannot see"
  elif [ "$fromstdin" = 1 ] && [ -z "$xtok" ]; then
    refuse "gh api under xargs takes arguments the hook cannot see"
  fi
  [ -n "$target$hidden" ] && refuse "gh api $m on a release, a git ref, a branch, its content or its rules"
  return 0
}

main() {
  depth=0 fromstdin=0 xtok= xout= pstk= pdir= gopts= copts= wrote= track= moved= chg= ghwrote=
  if [ -z "$loaded" ]; then
    case $input in *'\u'* | *'\\\n'*) refuse "the hook could not read this command, and an escape or a line join can spell anything" ;; esac
    mentions "$input" && refuse "the hook could not read this command, and it mentions a push, a tag, a release, a merge or the API"
    exit 0
  fi
  cmd=$jcmd
  # The decoding below must give back what the shell will see. It reads a \u escape other than
  # & < > ' as a space, and a backspace or form feed too, while the shell keeps the character in a
  # word: a # after it is no comment, and escapes can spell a guarded word. Bash also keeps a CR in
  # a word, where PowerShell ends a line. Claude Code escapes only rare control characters this
  # way, so each such escape is refused; in the cwd, every escape but a quote or a slash is.
  # Escaped backslashes are set aside first. A raw separator byte, which no valid JSON holds,
  # would decode as a backslash: refuse it too.
  case $input in *"$soh"*) refuse "the input holds a raw control character" ;; esac
  use_lang sh
  [ "$jtool" = PowerShell ] && use_lang ps
  cwd=$jcwd
  case $cmd$cwd in
    *\\*)
      rest=$(printf '%s' "$cmd" | sed -e 's/\\\\//g' -e 's/\\u0026//g' -e 's/\\u0027//g' -e 's/\\u003[cCeE]//g')
      case $rest in *\\[ubf]*) refuse "the command holds an escape the hook cannot read faithfully" ;; esac
      case $lang$rest in sh*\\r*) refuse "the command holds a carriage return, which Bash keeps in a word" ;; esac
      rest=$(printf '%s' "$cwd" | sed -e 's/\\\\//g' -e 's|\\["/]||g')
      case $rest in *\\*) refuse "the cwd holds an escape the hook cannot read faithfully" ;; esac
      ;;
  esac
  case $cwd$cmd in
    *\\*)
      # Both through one sed; the x keeps a trailing empty line.
      out=$(printf '%s\n%s\n' "$cwd" "$cmd" | unescape; printf x)
      out=${out%x}
      out=${out%"$nl"}
      dir=${out%%"$nl"*} cmd=${out#*"$nl"} ;;
    *) dir=$cwd ;;
  esac
  [ -n "$dir" ] || dir=$PWD
  # git also takes its configuration and repository from the environment (GIT_CONFIG_*, GIT_DIR,
  # HOME for the global file), but the checks below read git with the hook's own, and an alias
  # (git ship) need not say push. A name built from pieces that a plain expansion does not join,
  # or spelt by a command at run time, is beyond the hook, as is a script the command runs.
  in_time
  # env_awk reads a text with these in several ways, and nothing stops it once it runs.
  if [ "${#cmd}" -gt 60000 ]; then case $cmd in *[\`\{\\]*) too_long ;; esac; fi
  check_env "$cmd"
  in_time
  check_cmd "$cmd"
  exit 0
}

# Nothing guarded can run without one of these words: the common path ends here, before any other
# process starts.
loaded= t0= ci=0
if json_load; then
  loaded=1
  triggers() {
    case $1 in
      *[Gg][Ii][Tt]* | *[Gg][Hh]* | *[Pp][Uu][Ss][Hh]* | *[Tt][Aa][Gg]* | *[Rr][Ee][Ll][Ee][Aa][Ss][Ee]* | \
        *[Mm][Ee][Rr][Gg][Ee]* | *[Pp][Ww][Ss][Hh]* | *[Pp][Oo][Ww][Ee][Rr][Ss][Hh][Ee][Ll][Ll]* | *\\u* | *'\\\n'*) ;;
      *) return 1 ;;
    esac
  }
  if ! triggers "$jcmd"; then
    unquote "$jcmd"
    triggers "$joined" || in_pieces "$joined$nl$jcmd" || exit 0
  fi
fi
# The word separator is \037, not \001: bash 3.2, macOS's sh, uses \001 internally and drops it
# from IFS and expansions, so words never split and a git push went unseen.
soh=$(printf '\037')
# A failure of the hook itself fails closed for the commands it guards, open for the rest.
(main)
status=$?
case $status in 0 | 2) exit "$status" ;; esac
joined=
[ -z "$loaded" ] || unquote "$jcmd"
case $input in *'\u'* | *'\\\n'*) ;; *) mentions "$input$joined" || exit 0 ;; esac
printf 'push-guard: the hook failed (status %s) on a command that mentions a push, a tag, a release, a merge or the API. Hand over the command.\n' "$status" >&2
exit 2
