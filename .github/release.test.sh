#!/usr/bin/env bash
# Tests .github/release.sh: it refuses bad tags, mismatched manifests and a failing build, works in
# its own repository whatever the caller's directory, and a dry run writes one archive per channel
# and platform holding the binary (built for that platform, mode 0755), the repository's own
# channel.json and LICENSE (0644), and checksums that verify. Run from the repository root.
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
mkdir -p "$tmp/empty" "$tmp/mismatch/bad" "$tmp/broken/bad"
if out="$(RELEASE_ROOT="$tmp/empty" bash "$script" 2>&1)"; then fail "a directory without channels was accepted"; fi
case $out in *"no channels found"*) ;; *) fail "no channels: unexpected error: $out" ;; esac
printf '{"name": "other"}\n' >"$tmp/mismatch/bad/channel.json"
printf 'package main\n' >"$tmp/mismatch/bad/main.go"
if out="$(RELEASE_ROOT="$tmp/mismatch" bash "$script" 2>&1)"; then fail "a manifest naming another channel was accepted"; fi
case $out in *"does not name the channel bad"*) ;; *) fail "mismatch: unexpected error: $out" ;; esac
printf 'module example.com/broken\n\ngo 1.21\n' >"$tmp/broken/go.mod"
printf '{"name": "bad"}\n' >"$tmp/broken/bad/channel.json"
printf 'package main\n\nfunc main( {\n' >"$tmp/broken/bad/main.go"
cp LICENSE "$tmp/broken/"
if RELEASE_ROOT="$tmp/broken" bash "$script" >/dev/null 2>&1; then fail "a channel that does not compile was released"; fi
[ -z "$(find "$tmp/broken/dist" -maxdepth 1 -type f 2>/dev/null)" ] ||
	fail "a failed build left archives or checksums"

# Run from another directory: the script builds in its repository and leaves the caller's dist.
mkdir -p "$tmp/caller/dist"
touch "$tmp/caller/dist/keep"
(cd "$tmp/caller" && bash "$script" v0.0.0-test >/dev/null)
[ -f "$tmp/caller/dist/keep" ] || fail "the script removed the caller's dist"

for name in telegram discord slack matrix; do
	[ -f "dist/ada-channel-${name}_0.0.0-test_linux_amd64.tar.gz" ] || fail "the $name channel was not released"
done
[ -z "$(find dist -name '*echo*')" ] || fail "the echo channel was released"
[ ! -e dist/stage ] || fail "the staging directory was left in dist"
(cd dist && sha256sum -c --quiet SHA256SUMS) || fail "SHA256SUMS does not verify"

"$py" - dist <<'EOF' || fail "archive contents are wrong"
import os, struct, sys, tarfile, zipfile

dist = sys.argv[1]
want = {  # (os, arch) -> what the binary's header must say
    ("linux", "amd64"): ("elf", 0x3E), ("linux", "arm64"): ("elf", 0xB7),
    ("darwin", "amd64"): ("macho", 0x01000007), ("darwin", "arm64"): ("macho", 0x0100000C),
    ("windows", "amd64"): ("pe", 0x8664), ("windows", "arm64"): ("pe", 0xAA64),
}

def header(data):
    if data[:4] == b"\x7fELF":
        return ("elf", struct.unpack_from("<H", data, 18)[0])
    if data[:4] == b"\xcf\xfa\xed\xfe":
        return ("macho", struct.unpack_from("<I", data, 4)[0])
    if data[:2] == b"MZ":
        pe = struct.unpack_from("<I", data, 0x3C)[0]
        if data[pe:pe + 4] == b"PE\0\0":
            return ("pe", struct.unpack_from("<H", data, pe + 4)[0])
    return ("unknown", 0)

def source(path):
    with open(path, "rb") as f:
        return f.read()

errors, seen = [], 0
for archive in sorted(os.listdir(dist)):
    if archive == "SHA256SUMS":
        continue
    seen += 1
    stem = archive.removesuffix(".tar.gz").removesuffix(".zip")
    prefix, version, goos, arch = stem.split("_")
    name = prefix.removeprefix("ada-channel-")
    top = f"ada-channel-{name}"
    binary = top + (".exe" if goos == "windows" else "")
    members = {}  # name -> (mode, bytes)
    if archive.endswith(".zip"):
        if goos != "windows":
            errors.append(f"{archive}: zip for {goos}")
        with zipfile.ZipFile(os.path.join(dist, archive)) as z:
            for i in z.infolist():
                members[i.filename] = ((i.external_attr >> 16) & 0o777, z.read(i))
    else:
        if goos == "windows":
            errors.append(f"{archive}: tar.gz for windows")
        with tarfile.open(os.path.join(dist, archive)) as t:
            for m in t.getmembers():
                if m.isfile():
                    members[m.name] = (m.mode & 0o777, t.extractfile(m).read())
                elif not (m.isdir() and m.name == top):
                    errors.append(f"{archive}: unexpected member {m.name}")
    expected = {f"{top}/{binary}", f"{top}/channel.json", f"{top}/LICENSE"}
    if set(members) != expected:
        errors.append(f"{archive}: holds {sorted(members)}")
        continue
    mode, data = members[f"{top}/{binary}"]
    if mode != 0o755:
        errors.append(f"{archive}: binary mode {oct(mode)}")
    if header(data) != want[(goos, arch)]:
        errors.append(f"{archive}: binary header {header(data)}, want {want[(goos, arch)]}")
    for f, src in (("channel.json", os.path.join(name, "channel.json")), ("LICENSE", "LICENSE")):
        mode, data = members[f"{top}/{f}"]
        if mode != 0o644:
            errors.append(f"{archive}: {f} mode {oct(mode)}")
        if data != source(src):
            errors.append(f"{archive}: {f} differs from {src}")

channels = sorted(d for d in os.listdir(".") if d != "echo" and os.path.isfile(os.path.join(d, "channel.json")) and os.path.isfile(os.path.join(d, "main.go")))
if seen != len(channels) * 6:
    errors.append(f"{seen} archives for {len(channels)} channels, want {len(channels) * 6}")
for e in errors:
    print(e, file=sys.stderr)
sys.exit(1 if errors else 0)
EOF
rm -rf dist
echo "release.test: ok"
