#!/usr/bin/env bash
# Prepares a sysroot that pins the C library of the native modules.
#
# The sysroot holds the headers, startup files and shared libraries of an
# older distribution, so a module that is compiled against it keeps working on
# distributions that are older than the build host. The script reads the
# package index of that distribution from a Debian mirror and unpacks the
# packages it needs, which works on any host and does not depend on the
# distribution the build runs on. The default mirror is the Debian archive,
# because the suites used as a sysroot are past their support window.
#
# Usage:
#   ./desktop/scripts/prepare-sysroot.sh --arch <arm64|x64> [--suite bullseye]
#       [--output <dir>] [--mirror <url>]
set -euo pipefail

ARCH=""
SUITE="bullseye"
OUTPUT=""
MIRROR="${MIRROR:-https://archive.debian.org/debian}"

usage() {
  cat <<EOF
Usage: $0 --arch <arm64|x64> [--suite <suite>] [--output <dir>] [--mirror <url>]

Downloads the C library of the given suite for the given architecture and
unpacks it into a sysroot directory. The default output directory is
\$XDG_CACHE_HOME/minimax-code-sysroots/<suite>-<arch>.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --arch) ARCH="${2:?missing value}"; shift 2 ;;
    --suite) SUITE="${2:?missing value}"; shift 2 ;;
    --output) OUTPUT="${2:?missing value}"; shift 2 ;;
    --mirror) MIRROR="${2:?missing value}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 1 ;;
  esac
done

if [ -z "$ARCH" ]; then
  usage >&2
  exit 1
fi

case "$ARCH" in
  arm64) DEB_ARCH=arm64; TRIPLE=aarch64-linux-gnu ;;
  x64) DEB_ARCH=amd64; TRIPLE=x86_64-linux-gnu ;;
  *) echo "Unsupported architecture: $ARCH" >&2; exit 1 ;;
esac

CACHE_ROOT="${XDG_CACHE_HOME:-$HOME/.cache}/minimax-code-sysroots"
OUTPUT="${OUTPUT:-$CACHE_ROOT/$SUITE-$DEB_ARCH}"
PACKAGE_DIR="$CACHE_ROOT/packages/$SUITE-$DEB_ARCH"

for command in curl python3 dpkg-deb; do
  command -v "$command" >/dev/null || { echo "$command is required" >&2; exit 1; }
done

# The packages that a compile and link against the C library needs.
PACKAGES=(
  "libc6"
  "libc6-dev"
  "linux-libc-dev"
  "libstdc++6"
  "libstdc++-10-dev"
  "libgcc-10-dev"
)

mkdir -p "$PACKAGE_DIR" "$OUTPUT"

INDEX="$PACKAGE_DIR/Packages.gz"
if [ ! -f "$INDEX" ]; then
  echo "Reading $MIRROR/dists/$SUITE/main/binary-$DEB_ARCH/Packages.gz"
  curl -fsSL --retry 3 -o "$INDEX" \
    "$MIRROR/dists/$SUITE/main/binary-$DEB_ARCH/Packages.gz"
fi

# The index lists one version per package. Pick the entry of every package the
# sysroot needs and fail when the suite does not carry it.
WANTED="$(python3 - "$INDEX" "${PACKAGES[@]}" <<'PY'
import gzip
import sys

index, wanted = sys.argv[1], set(sys.argv[2:])
found = {}
with gzip.open(index, "rt", encoding="utf-8", errors="replace") as handle:
    stanza = {}
    for line in handle:
        if line.strip():
            key, _, value = line.partition(":")
            stanza[key.strip()] = value.strip()
            continue
        name = stanza.get("Package")
        if name in wanted and name not in found:
            found[name] = (stanza["Version"], stanza["Filename"], stanza.get("SHA256", ""))
        stanza = {}
    name = stanza.get("Package")
    if name in wanted and name not in found:
        found[name] = (stanza["Version"], stanza["Filename"], stanza.get("SHA256", ""))

missing = sorted(wanted - set(found))
if missing:
    sys.exit("Not in the index: " + ", ".join(missing))
for name in sorted(found):
    print("\t".join((name,) + found[name]))
PY
)"

while IFS=$'\t' read -r name version filename sha256; do
  [ -n "$name" ] || continue
  archive="$PACKAGE_DIR/${filename##*/}"
  if [ ! -f "$archive" ]; then
    echo "Downloading $name $version"
    curl -fsSL --retry 3 -o "$archive.part" "$MIRROR/$filename"
    mv "$archive.part" "$archive"
  fi
  if [ -n "$sha256" ]; then
    echo "$sha256  $archive" | sha256sum -c --quiet -
  fi
  dpkg-deb -x "$archive" "$OUTPUT"
done <<< "$WANTED"

# The distribution links its libraries with absolute paths, for example
# /usr/lib/aarch64-linux-gnu/libm.so -> /lib/aarch64-linux-gnu/libm.so.6.
# Inside the sysroot those links have to point at the sysroot, otherwise the
# linker picks up the C library of the build host.
fixed=0
while IFS= read -r link; do
  target="$(readlink "$link")"
  case "$target" in
    /*) ;;
    *) continue ;;
  esac
  if [ -e "$OUTPUT$target" ]; then
    relative="$(python3 - "$link" "$OUTPUT$target" <<'PY'
import os
import sys
link, target = sys.argv[1], sys.argv[2]
print(os.path.relpath(target, os.path.dirname(link)))
PY
)"
    ln -sfn "$relative" "$link"
    fixed=$((fixed + 1))
  fi
done < <(find "$OUTPUT" -type l)

# The build links the C++ runtime statically, so both archives have to be there.
GCC_DIR="$(find "$OUTPUT/usr/lib/gcc/$TRIPLE" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort -V | tail -1)"
if [ -z "$GCC_DIR" ]; then
  echo "No compiler support files for $TRIPLE in the sysroot." >&2
  exit 1
fi
for archive in libstdc++.a libgcc.a; do
  [ -f "$GCC_DIR/$archive" ] || { echo "Missing $GCC_DIR/$archive" >&2; exit 1; }
done

echo "Sysroot ready: $OUTPUT ($fixed symlink(s) rewritten)"
