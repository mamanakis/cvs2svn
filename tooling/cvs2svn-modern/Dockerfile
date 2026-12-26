# syntax=docker/dockerfile:1
# build-and-test.sh requires a reviewed digest for this image or an approved mirror.
ARG PYPY_BASE=docker.io/library/pypy:2.7-8.1.1-slim-trixie
FROM ${PYPY_BASE} AS gdbm-builder
USER root
RUN set -eux; \
    mkdir /gdbm-extension; \
    apt-get update; \
    apt-get install -y --no-install-recommends libgdbm6t64; \
    if ! pypy -c 'import gdbm'; then \
        apt-get install -y --no-install-recommends gcc libc6-dev libgdbm-dev; \
        cd /opt/pypy/lib_pypy; \
        pypy _gdbm_build.py; \
        pypy -c 'import gdbm'; \
        cp ./_gdbm_cffi*.so /gdbm-extension/; \
    fi; \
    rm -rf /var/lib/apt/lists/*

FROM ${PYPY_BASE} AS runtime
USER root
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends cvs libgdbm6t64 rcs subversion; \
    rm -rf /var/lib/apt/lists/*; \
    groupadd --gid 10001 cvsconvert; \
    useradd --uid 10001 --gid 10001 --create-home --no-log-init cvsconvert; \
    install -d -o 10001 -g 10001 -m 0700 /scratch /out; \
    install -d -m 0755 /cvs /config
COPY --from=gdbm-builder /gdbm-extension/ /opt/pypy/lib_pypy/
COPY --from=converter /cvs2svn /COPYING /opt/cvs2svn/
COPY --from=converter /cvs2svn_lib/ /opt/cvs2svn/cvs2svn_lib/
COPY --from=converter /cvs2svn_rcsparse/ /opt/cvs2svn/cvs2svn_rcsparse/
ENV HOME=/home/cvsconvert \
    TMPDIR=/scratch \
    PYTHONDONTWRITEBYTECODE=1
USER 10001:10001
WORKDIR /out
ENTRYPOINT ["pypy", "/opt/cvs2svn/cvs2svn"]
CMD ["--help"]
