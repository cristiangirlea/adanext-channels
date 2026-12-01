#!/usr/bin/env bash
# Builds the release archives for one version into dist/. Every top-level directory with a
# channel.json and a main.go is a channel, except echo (a test reference). Each channel gets one
# archive per platform, holding a directory ada-channel-<name>/ with the binary, its channel.json
# and the licence: a .tar.gz on Linux and macOS, a .zip on Windows. SHA256SUMS covers them all.
# The release workflow runs it on a v* tag; run it by hand to check a release before tagging:
#
#   bash .github/release.sh v0.1.0
#
# Without a tag it builds v0.0.0-dev, which is how CI dry-runs it. The repository is one Go
# module, so a release is a root vX.Y.Z tag; there are no per-channel tags. It works in the
# repository holding it (RELEASE_ROOT overrides that, for its tests) and replaces its dist/.
set -euo pipefail
cd "${RELEASE_ROOT:-$(dirname "$0")/..}"

tag="${1:-v0.0.0-dev}"
if ! [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
	echo "tag $tag is not a version (vMAJOR.MINOR.PATCH, optionally -suffix)" >&2
	exit 1
fi
version="${tag#v}"

py="$(command -v python3 || command -v python || true)"
if [ -z "$py" ]; then
	echo "python3 is needed to write the archives" >&2
	exit 1
fi

channels=()
for dir in */; do
	name="${dir%/}"
	[ "$name" = echo ] && continue
	[ -f "$name/channel.json" ] && [ -f "$name/main.go" ] || continue
	if ! grep -Eq "\"name\"[[:space:]]*:[[:space:]]*\"$name\"" "$name/channel.json"; then
		echo "$name/channel.json does not name the channel $name" >&2
		exit 1
	fi
	channels+=("$name")
done
if [ ${#channels[@]} -eq 0 ]; then
	echo "no channels found; run from the repository root" >&2
	exit 1
fi

rm -rf dist
mkdir -p dist/stage
for name in "${channels[@]}"; do
	for target in linux/amd64 linux/arm64 darwin/amd64 darwin/arm64 windows/amd64 windows/arm64; do
		os="${target%/*}"
		arch="${target#*/}"
		bin="ada-channel-$name"
		[ "$os" = windows ] && bin="$bin.exe"
		base="ada-channel-${name}_${version}_${os}_${arch}"
		stage="dist/stage/$base/ada-channel-$name"
		mkdir -p "$stage"
		echo "building $base"
		CGO_ENABLED=0 GOOS="$os" GOARCH="$arch" go build -trimpath -ldflags="-s -w" -o "$stage/$bin" "./$name"
		cp "$name/channel.json" LICENSE "$stage/"
		ext=tar.gz
		[ "$os" = windows ] && ext=zip
		"$py" - "dist/stage/$base" "ada-channel-$name" "$bin" "dist/$base.$ext" <<'PY'
# Writes the archive with fixed modes (the binary 0755, the rest 0644), so it is the same when
# built on a filesystem that keeps no execute bit.
import os, sys, tarfile, zipfile
stage, top, binary, out = sys.argv[1:]
files = sorted(os.listdir(os.path.join(stage, top)))
def mode(name):
    return 0o755 if name == binary else 0o644
if out.endswith(".zip"):
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        for name in files:
            info = zipfile.ZipInfo(top + "/" + name, (1980, 1, 1, 0, 0, 0))
            info.external_attr = (0o100000 | mode(name)) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            with open(os.path.join(stage, top, name), "rb") as f:
                z.writestr(info, f.read())
else:
    def fix(t):
        t.uid = t.gid = 0
        t.uname = t.gname = ""
        t.mode = 0o755 if t.isdir() else mode(os.path.basename(t.name))
        return t
    with tarfile.open(out, "w:gz") as t:
        t.add(os.path.join(stage, top), arcname=top, filter=fix)
PY
	done
done
rm -rf dist/stage
(cd dist && sha256sum ada-channel-* > SHA256SUMS)
cat dist/SHA256SUMS
