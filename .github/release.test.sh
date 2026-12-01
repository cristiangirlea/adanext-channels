#!/usr/bin/env bash
# Tests .github/release.sh: it refuses bad tags and mismatched manifests, and a dry run writes one
# archive per channel and platform, each with the binary, channel.json and LICENSE, and checksums
# that verify. Run from the repository root; CI runs it on Linux.
set -euo pipefail

root="$(pwd)"
script="$root/.github/release.sh"
py="$(command -v python3 || command -v python)"
fail() {
	echo "release.test: $*" >&2
	exit 1
}

for bad in 0.1.0 v1 v1.2 v1.2.3.4 'v1.2.3 x' 'v1.2.3;x'; do
	if out="$(bash "$script" "$bad" 2>&1)"; then fail "tag '$bad' was accepted"; fi
	case $out in *"is not a version"*) ;; *) fail "tag '$bad': unexpected error: $out" ;; esac
done

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/empty" "$tmp/mismatch/bad"
if out="$(cd "$tmp/empty" && bash "$script" 2>&1)"; then fail "a directory without channels was accepted"; fi
case $out in *"no channels found"*) ;; *) fail "no channels: unexpected error: $out" ;; esac
printf '{"name": "other"}\n' >"$tmp/mismatch/bad/channel.json"
printf 'package main\n' >"$tmp/mismatch/bad/main.go"
if out="$(cd "$tmp/mismatch" && bash "$script" 2>&1)"; then fail "a manifest naming another channel was accepted"; fi
case $out in *"does not name the channel bad"*) ;; *) fail "mismatch: unexpected error: $out" ;; esac

bash "$script" v0.0.0-test >/dev/null
channels=()
for dir in */; do
	name="${dir%/}"
	[ "$name" != echo ] && [ -f "$name/channel.json" ] && [ -f "$name/main.go" ] && channels+=("$name")
done
[ ${#channels[@]} -ge 4 ] || fail "expected at least the four chat channels, found ${channels[*]}"
[ -z "$(find dist -name '*echo*')" ] || fail "the echo channel was released"
[ ! -e dist/stage ] || fail "the staging directory was left in dist"
want=$((${#channels[@]} * 6 + 1))
got="$(find dist -type f | wc -l)"
[ "$got" -eq "$want" ] || fail "dist holds $got files, want $want"

for name in "${channels[@]}"; do
	for target in linux_amd64 linux_arm64 darwin_amd64 darwin_arm64; do
		a="dist/ada-channel-${name}_0.0.0-test_$target.tar.gz"
		[ -f "$a" ] || fail "missing $a"
		list="$(tar -tzf "$a" | sort | tr '\n' ' ')"
		[ "$list" = "ada-channel-$name/ ada-channel-$name/LICENSE ada-channel-$name/ada-channel-$name ada-channel-$name/channel.json " ] ||
			fail "$a holds: $list"
		mode="$(tar -tvzf "$a" "ada-channel-$name/ada-channel-$name" | cut -c1-10)"
		case $mode in -rwx*) ;; *) fail "$a: the binary is not executable ($mode)" ;; esac
	done
	for target in windows_amd64 windows_arm64; do
		a="dist/ada-channel-${name}_0.0.0-test_$target.zip"
		[ -f "$a" ] || fail "missing $a"
		list="$("$py" - "$a" <<'EOF'
import sys, zipfile
print(" ".join(sorted(n for n in zipfile.ZipFile(sys.argv[1]).namelist() if not n.endswith("/"))))
EOF
)"
		list="${list%$'\r'}"
		[ "$list" = "ada-channel-$name/LICENSE ada-channel-$name/ada-channel-$name.exe ada-channel-$name/channel.json" ] ||
			fail "$a holds: $list"
	done
done
(cd dist && sha256sum -c --quiet SHA256SUMS) || fail "SHA256SUMS does not verify"
rm -rf dist
echo "release.test: ok (${channels[*]})"
