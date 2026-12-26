# On-demand CVS-to-Subversion conversion

This is an opt-in container build; it does not replace any existing Dockerfile,
update the converter, or change job-specific conversion rules. It uses PyPy 2.7
on Debian 13 (Trixie) and builds against the exact converter source you provide.
Use an approved, clean checkout of the same commit or release as your existing
image. The expected upstream layout is `cvs2svn`, `COPYING`, `cvs2svn_lib/`, and
`cvs2svn_rcsparse/`; if your fork uses other in-tree runtime files, review and add
them to the staged source and Dockerfile. This target only packages `cvs2svn`.

## Build and test (local or CI)

Requires a Linux-container Docker Engine, a current Docker Buildx/BuildKit, and
access to your approved base-image registry and Debian package sources. From the
repository root, inspect the approved base image (or its approved mirror):

```sh
base_tag=docker.io/library/pypy:2.7-8.1.1-slim-trixie
docker buildx imagetools inspect "$base_tag"
```

Record the reviewed top-level digest in your CI configuration or project lock
configuration. Use the full `tag@sha256:...` reference, not the mutable tag alone.
Set `PLATFORM=linux/arm64` on an ARM64 runner if needed; the default is
`linux/amd64`. Use a native runner or a builder with the corresponding emulation.
Build and gate the result with this command:

```sh
# Substitute the reviewed digest and the path to the matching converter source.
export PYPY_BASE="$base_tag@sha256:<reviewed-64-hex-digest>"
./tooling/cvs2svn-modern/build-and-test.sh /path/to/cvs2svn-source cvs2svn-modern:local
```

Pass `.` as the source path if this is the converter checkout. Use the same
command as a required CI step before any publish step. It installs packages from
current Debian repositories, runs the smoke test offline in the **built image**
as its non-root user, and tags the requested output only after the gate passes.
If the test fails, any older local image with the requested tag remains unchanged;
CI must not publish after a failed build. Keep the default internal extraction
backend, or set `CVS2SVN_BACKEND=rcs` or `CVS2SVN_BACKEND=cvs` to test the backend
your job actually uses. The gate checks GNU dbm, converts a synthetic CVS fixture,
loads and verifies the dump, and checks branch, tag, text, deletion, and commit
metadata. It does not prove all real repositories will convert identically.

## Run a conversion

Use a trusted filesystem copy of the CVS repository, not a checked-out working
copy. The default container identity is numeric UID/GID `10001:10001`. Make the
input readable and traversable by that identity, and provision distinct empty
scratch and output directories writable by it (account for user-namespace
mapping when applicable). Use absolute paths visible to the Docker daemon; avoid
a comma in any path passed to `--mount`. Size scratch for the real migration.

```sh
CVS_COPY=/absolute/path/to/cvs-repository-copy
SCRATCH=/absolute/path/to/empty-scratch
OUT=/absolute/path/to/empty-output
docker run --rm --network=none --read-only --cap-drop=ALL \
  --security-opt=no-new-privileges \
  --mount "type=bind,source=$CVS_COPY,target=/cvs,readonly" \
  --mount "type=bind,source=$SCRATCH,target=/scratch" \
  --mount "type=bind,source=$OUT,target=/out" \
  cvs2svn-modern:local \
  --use-internal-co --tmpdir=/scratch/convert --dumpfile=/out/repo.svndump /cvs
```

Use `/cvs/MODULE` instead of `/cvs` for a single module. For an existing
`--options` workflow, add a read-only bind mount for the trusted options file at
`/config/migration.options` and use `--options=/config/migration.options` **in
place of** the example CLI arguments. Map the options file's input, scratch,
and output paths to `/cvs`, `/scratch`, and `/out`; preserve its conversion rules.
The options file is Python code: do not run an untrusted file. Never relax the
read-only input mount to work around an extraction backend failure.

Before switching a real job, compare old and new output on a representative CVS
copy with the same options. Load the dumps into clean SVN repositories and
compare selected historical file bytes, branch/tag layout and ancestry, authors,
dates, and log messages. Do not use dump byte equality as the only criterion.
Keep the existing process until this comparison passes. If PyPy fails parity,
assess Canonical's patched `python2.7` on Ubuntu 22.04 via approved Ubuntu Pro
ESM Apps access. Reuse the same acceptance checks for that separate fallback.

Recheck the reviewed base digest and rebuild with the fixture periodically and
before an actual migration. A base digest pins the base, not live Debian package
versions. The newer base does not make the converter actively maintained.
