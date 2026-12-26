#!/bin/sh
set -eu
umask 077
[ "$(id -u)" -ne 0 ] || { printf '%s\n' 'Smoke test must run as non-root.' >&2; exit 1; }

case ${CVS2SVN_BACKEND:-internal} in
    internal) backend=--use-internal-co ;;
    rcs) backend=--use-rcs ;;
    cvs) backend=--use-cvs ;;
    *) printf '%s\n' 'Unknown CVS2SVN_BACKEND.' >&2; exit 1 ;;
esac

tmp=$(mktemp -d)
cvsrepo=$tmp/cvs
svnrepo=$tmp/svn
cleanup() {
    if [ -d "$cvsrepo" ]; then chmod -R u+w "$cvsrepo" || :; fi
    rm -rf -- "$tmp"
}
trap cleanup 0
trap 'exit 1' HUP INT TERM
export HOME="$tmp/home" TZ=UTC
mkdir -p "$HOME" "$cvsrepo" "$tmp/seed" "$tmp/scratch" "$tmp/out"

# Fail if the exact runtime cannot persist and read a GNU dbm record.
pypy - "$tmp/scratch/probe.gdbm" <<'PY'
import gdbm
import sys

path = sys.argv[1]
with_db = gdbm.open(path, 'n')
try:
    with_db['probe'] = 'retained'
finally:
    with_db.close()
with_db = gdbm.open(path, 'r')
try:
    if with_db['probe'] != 'retained':
        raise RuntimeError('GNU dbm round trip failed')
finally:
    with_db.close()
PY

# Use a real local CVS repository, not working-tree files or a saved SVN dump.
cvs_run() { cvs -f -d "$cvsrepo" "$@"; }
cvs_run init
(
    cd "$tmp/seed"
    printf '%s\n' 'initial text' > story.txt
    printf '%s\n' 'obsolete text' > obsolete.txt
    cvs_run import -m 'fixture: import' demo vendor_seed seed_release
)
(
    cd "$tmp"
    cvs_run checkout -d trunk-wc demo
    cvs_run checkout -d branch-wc demo
)
(
    cd "$tmp/trunk-wc"
    # CVS uses second-resolution file timestamps to spot changes.
    sleep 1
    printf '%s\n' 'before branching' > story.txt
    cvs_run commit -m 'fixture: trunk before branch' story.txt
    cvs_run tag release_one
    cvs_run tag -b fix_branch
    sleep 1
    printf '%s\n' 'trunk final' > story.txt
    cvs_run commit -m 'fixture: trunk update' story.txt
    sleep 1
    cvs_run remove -f obsolete.txt
    cvs_run commit -m 'fixture: delete obsolete' obsolete.txt
)
(
    cd "$tmp/branch-wc"
    cvs_run update -r fix_branch
    sleep 1
    printf '%s\n' 'branch final' > story.txt
    cvs_run commit -m 'fixture: branch update' story.txt
)
chmod -R a-w "$cvsrepo"

dump=$tmp/out/demo.svndump
pypy /opt/cvs2svn/cvs2svn "$backend" --tmpdir="$tmp/scratch/convert" \
    --dumpfile="$dump" "$cvsrepo/demo"
test -s "$dump"
svnadmin create "$svnrepo"
svnadmin load "$svnrepo" < "$dump"
svnadmin verify "$svnrepo"

expect_file() {
    printf '%s\n' "$1" > "$tmp/expected"
    svnlook cat "$svnrepo" "$2" > "$tmp/actual"
    diff -u "$tmp/expected" "$tmp/actual"
}
expect_file 'trunk final' trunk/story.txt
expect_file 'branch final' branches/fix_branch/story.txt
expect_file 'before branching' tags/release_one/story.txt
expect_file 'obsolete text' tags/release_one/obsolete.txt

svnlook tree "$svnrepo" trunk > "$tmp/tree"
if grep -Fq 'obsolete.txt' "$tmp/tree"; then
    printf '%s\n' 'Deleted file still exists in trunk.' >&2
    exit 1
fi
svn log --xml --verbose "file://$svnrepo" > "$tmp/history.xml"
pypy - "$tmp/history.xml" "$(id -un)" <<'PY'
import sys
import xml.etree.ElementTree as ET

expected = [
    ('fixture: trunk before branch', 'M', '/trunk/story.txt'),
    ('fixture: trunk update', 'M', '/trunk/story.txt'),
    ('fixture: delete obsolete', 'D', '/trunk/obsolete.txt'),
    ('fixture: branch update', 'M', '/branches/fix_branch/story.txt'),
]
log = ET.parse(sys.argv[1]).getroot()
for message, action, path in expected:
    entries = [entry for entry in log.findall('logentry')
               if entry.findtext('msg') == message]
    if not any(entry.findtext('author') == sys.argv[2] and
               any(node.get('action') == action and node.text == path
                   for node in entry.findall('paths/path'))
               for entry in entries):
        raise SystemExit('Expected SVN history not found: %s (%s %s)'
                         % (message, action, path))
PY
printf '%s\n' 'CVS-to-SVN smoke test passed.'
