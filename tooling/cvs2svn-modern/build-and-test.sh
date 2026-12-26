#!/bin/sh
set -eu

die() { printf '%s\n' "$*" >&2; exit 1; }
[ "$#" -ge 1 ] && [ "$#" -le 2 ] || \
    die "Usage: PYPY_BASE=<image>@sha256:<digest> $0 CONVERTER_SOURCE_DIR [OUTPUT_IMAGE]"

case ${PYPY_BASE:-} in
    ?*@sha256:*) digest=${PYPY_BASE##*@sha256:} ;;
    *) die 'Set PYPY_BASE to a reviewed image reference ending in @sha256:<digest>.' ;;
esac
case $digest in
    *[!0123456789abcdef]*) die 'PYPY_BASE digest must be lowercase hexadecimal.' ;;
esac
[ "${#digest}" -eq 64 ] || die 'PYPY_BASE digest must contain 64 hexadecimal characters.'

backend=${CVS2SVN_BACKEND:-internal}
case $backend in
    internal|rcs|cvs) ;;
    *) die 'CVS2SVN_BACKEND must be internal, rcs, or cvs.' ;;
esac

here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
source_dir=$(CDPATH='' cd -- "$1" && pwd -P)
image=${2:-cvs2svn-modern:local}
[ -f "$source_dir/cvs2svn" ] && [ -f "$source_dir/COPYING" ] && \
    [ -f "$source_dir/cvs2svn_lib/__init__.py" ] && \
    [ -f "$source_dir/cvs2svn_rcsparse/__init__.py" ] || \
    die 'Pass a cvs2svn source tree containing cvs2svn, COPYING, cvs2svn_lib, and cvs2svn_rcsparse.'

tmp=$(mktemp -d "${TMPDIR:-/tmp}/cvs2svn-build.XXXXXXXX")
candidate="cvs2svn-candidate:${tmp##*.}"
cleanup() {
    docker image rm "$candidate" >/dev/null 2>&1 || :
    rm -rf -- "$tmp"
}
trap cleanup 0
trap 'exit 1' HUP INT TERM

# Send only the converter files, not the rest of the checkout, to the builder.
mkdir "$tmp/converter"
cp -R -- "$source_dir/cvs2svn" "$source_dir/COPYING" \
    "$source_dir/cvs2svn_lib" "$source_dir/cvs2svn_rcsparse" "$tmp/converter/"
find "$tmp/converter" -type f \( -name '*.pyc' -o -name '*.pyo' \) -delete

docker buildx build --load --pull --no-cache \
    --platform "${PLATFORM:-linux/amd64}" \
    --build-arg "PYPY_BASE=$PYPY_BASE" \
    --build-context "converter=$tmp/converter" \
    --tag "$candidate" "$here"

# Exercise the exact image that will be tagged, as its default non-root user.
docker run --rm --interactive --network=none --read-only --cap-drop=ALL \
    --security-opt=no-new-privileges \
    --tmpfs /tmp:rw,nosuid,nodev,noexec,mode=1777,size=128m \
    --workdir /tmp --env TMPDIR=/tmp --env "CVS2SVN_BACKEND=$backend" \
    --entrypoint /bin/sh "$candidate" -s < "$here/smoke.sh"

docker image tag "$candidate" "$image"
printf 'Smoke test passed (%s); tagged %s\n' "$backend" "$image"
