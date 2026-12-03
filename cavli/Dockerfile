# syntax=docker/dockerfile:1.7
#
# Cavli build environment: ONE image for cqm220-0, cqm220-3, cqm211, cqm212 and aq62.
#
# OS + light host tools only (python 2.7/3.6/3.8/3.10/3.12, gcc-10, repo, dtc, nanopb, rclone, gh, the Yocto and
# TelAF host tools). NO bundle: no Qualcomm tools, kernel tools, compilers or caches. They are mounted at run time
# as one directory on /pkg, filled by cavli-download (in the image). The image contains nothing proprietary.
#
# Build (context is cqm22x/, which holds entrypoint.sh, doctor.sh, sectools-shim and vendor/):
#   docker build -f cavli/Dockerfile --build-arg IMAGE_VERSION=1.3.0 -t cavli-buildenv:1.3.0 cqm22x
#
# Same packages as cqm22x-buildenv:1.1.7 (which already carries the aq62 tools) under a new name and tag.
# Rules: every download pinned by sha256; UID/GID mapped at run time by entrypoint.sh (no per-user image).

FROM ubuntu:22.04@sha256:3b06811b2afd352be909dd088a004166d665dc76d38b13eada33522a9d915c6f

ARG PYTHON27_VERSION=2.7.18
ARG PYTHON27_SHA256=da3080e3b488f648a3d7a4560ddee895284c3380b11d6de75edb986526b9a814
ARG PYTHON36_VERSION=3.6.9
ARG PYTHON36_SHA256=47fc92a1dcb946b9ed0abc311d3767b7215c54e655b17fd1d3f9b538195525aa
ARG PYTHON38_VERSION=3.8.12
ARG PYTHON38_SHA256=316aa33f3b7707d041e73f246efedb297a70898c4b91f127f66dc8d80c596f1a
ARG PYTHON312_VERSION=3.12.14
ARG PYTHON312_SHA256=6c6df908d2c3fd24e6d76869e92542abd0f33aec9dfc18df8875f89660286d43
ARG DTC_VERSION=1.6.0
ARG DTC_SHA256=3d15dee7126a6c4a015ab47ec908cab13e39774b0315efaaebb223cb4a4d349c
ARG RCLONE_VERSION=1.65.2
ARG RCLONE_SHA256=2155ea2c225272a6f78b2aa4547bb587c40b007586e73b41b31c59edba64f8fe
ARG NANOPB_VERSION=0.4.8
ARG NANOPB_SHA256=0a111c1f4fd6a318805c7b9f4e2b5f59196aa97e4d0ea6a81bc8bad95c728398
ARG GH_CLI_VERSION=2.101.0
ARG GH_CLI_SHA256=f876a3b87bf67c94f773d17becca4dc7340b056dab901473a9260ee2a73e237b
# The repo launcher is fetched as the versioned repo-<ver>. The unversioned
# "repo" is re-published in place by Google (2.71 on 2026-10-28 broke the old
# pin). To move on: verify the new repo-<ver>, then bump both values.
ARG REPO_VERSION=2.65
ARG REPO_SHA256=1211b57b57e4122a9c546295a59b37d24068f1164d0e87bef096d5323c413e4f

SHELL ["/bin/bash", "-euo", "pipefail", "-c"]
ENV DEBIAN_FRONTEND=noninteractive

# ---------------------------------------------------------------------------
# 1. Distro packages
#    Grouped into one layer with a single cleanup. gcc-10 is required: the
#    Qualcomm build scripts and the from-source Python 3.6 both miscompile or
#    crash under gcc-11.
#    libffi-dev MUST be present before Python is built from source, otherwise
#    the resulting interpreter has no _ctypes module.
#    chrpath cpio diffstat: bitbake HOSTTOOLS (cqm211/yocto) refuses to start
#    without them.
#    liblzo2-2: mkfs.ubifs (meta, all products) links against liblzo2.so.2.
#    bc: Buildroot's host dependency check refuses to start without it.
# ---------------------------------------------------------------------------
RUN apt-get update && apt-get install -y --no-install-recommends \
        bc bison boxes build-essential ca-certificates chrpath clang cpio curl \
        dh-autoreconf diffstat \
        file flex g++ g++-10 g++-multilib gawk gcc-10 gcc-multilib gettext git \
        git-lfs gnupg libcurl4-gnutls-dev libexpat1-dev libffi-dev liblzo2-2 \
        libncurses5 libncurses5-dev libssl-dev libxml-parser-perl libyaml-dev \
        libz-dev locales p7zip-full pigz pkg-config python3-dev python3-pip \
        python3-setuptools python3-venv rsync squashfs-tools ssh-client sudo \
        swig tzdata unzip uuid-dev vim wget xz-utils zip zlib1g-dev zstd \
    && apt-get clean && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# 2. Locale — pinned to en_US.UTF-8.
#    The old image left LANG unset (POSIX), while the CI host ran en_US.UTF-8.
#    That silently changes `sort` collation and Python's default text encoding,
#    so the same source could produce different output in the two places.
#    Baking it here also removes the `sudo locale-gen` call the app build used
#    to make at runtime.
# ---------------------------------------------------------------------------
RUN locale-gen en_US.UTF-8 && update-locale LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
ENV LANG=en_US.UTF-8 \
    LANGUAGE=en_US:en \
    LC_ALL=en_US.UTF-8

# ---------------------------------------------------------------------------
# 3. Default C/C++ compiler = gcc-10
# ---------------------------------------------------------------------------
RUN update-alternatives --install /usr/bin/gcc gcc /usr/bin/gcc-10 30 \
    && update-alternatives --install /usr/bin/gcc gcc /usr/bin/gcc-11 20 \
    && update-alternatives --install /usr/bin/g++ g++ /usr/bin/g++-10 30 \
    && update-alternatives --install /usr/bin/g++ g++ /usr/bin/g++-11 20 \
    && update-alternatives --install /usr/bin/cc  cc  /usr/bin/gcc 30 \
    && update-alternatives --install /usr/bin/c++ c++ /usr/bin/g++ 30 \
    && update-alternatives --set cc  /usr/bin/gcc \
    && update-alternatives --set c++ /usr/bin/g++

# ---------------------------------------------------------------------------
# 4. Python 2.7, 3.6 and 3.8 from source (3.10 comes from the distro).
#    Each module of the firmware build pins its own interpreter:
#      apps/openwrt -> 3.8, modem -> 3.8, meta -> 3.8, boot -> 3.10,
#      ota (releasetools) -> 2.7
#    2.7 is `make altinstall`: only python2.7 (+ python2 symlink), so the
#    python/python3 alternatives below are untouched.
#    The previous image wrote `make -j$(npoc)` — a typo that expanded to the
#    empty string, so both interpreters were built single-threaded.
# ---------------------------------------------------------------------------
RUN cd /tmp \
    && curl -fsSLO "https://www.python.org/ftp/python/${PYTHON27_VERSION}/Python-${PYTHON27_VERSION}.tgz" \
    && echo "${PYTHON27_SHA256}  Python-${PYTHON27_VERSION}.tgz" | sha256sum -c - \
    && tar -xf "Python-${PYTHON27_VERSION}.tgz" \
    && cd "Python-${PYTHON27_VERSION}" \
    && ./configure --prefix=/usr --with-ensurepip=no \
    && make -j"$(nproc)" && make altinstall \
    && ln -sf /usr/bin/python2.7 /usr/bin/python2 \
    && cd /tmp && rm -rf "Python-${PYTHON27_VERSION}" "Python-${PYTHON27_VERSION}.tgz"

RUN cd /tmp \
    && curl -fsSLO "https://www.python.org/ftp/python/${PYTHON36_VERSION}/Python-${PYTHON36_VERSION}.tgz" \
    && echo "${PYTHON36_SHA256}  Python-${PYTHON36_VERSION}.tgz" | sha256sum -c - \
    && tar -xf "Python-${PYTHON36_VERSION}.tgz" \
    && cd "Python-${PYTHON36_VERSION}" \
    && ./configure --prefix=/usr --with-ensurepip=no \
    && make -j"$(nproc)" && make install \
    && cd /tmp && rm -rf "Python-${PYTHON36_VERSION}" "Python-${PYTHON36_VERSION}.tgz"

RUN cd /tmp \
    && curl -fsSLO "https://www.python.org/ftp/python/${PYTHON38_VERSION}/Python-${PYTHON38_VERSION}.tgz" \
    && echo "${PYTHON38_SHA256}  Python-${PYTHON38_VERSION}.tgz" | sha256sum -c - \
    && tar -xf "Python-${PYTHON38_VERSION}.tgz" \
    && cd "Python-${PYTHON38_VERSION}" \
    && ./configure --prefix=/usr --enable-optimizations --with-ensurepip=no \
    && make -j"$(nproc)" && make install \
    && cd /tmp && rm -rf "Python-${PYTHON38_VERSION}" "Python-${PYTHON38_VERSION}.tgz"

# lsb_release shim: some Qualcomm scripts import it from the interpreter's
# own site-packages rather than the distro path.
RUN for v in 3.6 3.8; do \
        mkdir -p "/usr/lib/python${v}/site-packages"; \
        ln -sf /usr/share/pyshared/lsb_release.py "/usr/lib/python${v}/site-packages/lsb_release.py"; \
    done

# pip for each interpreter.
# Each old interpreter needs its own bootstrap: the generic get-pip.py now
# refuses to run on anything below 3.10, and pypa keeps per-version copies
# under /pip/<version>/ precisely for this case.
# future: modem/meta (python3.8, see the interpreter map above) import
# `past`, which ships inside the `future` package.
RUN cd /tmp \
    && curl -fsSL https://bootstrap.pypa.io/pip/3.6/get-pip.py -o get-pip36.py \
    && curl -fsSL https://bootstrap.pypa.io/pip/3.8/get-pip.py -o get-pip38.py \
    && curl -fsSL https://bootstrap.pypa.io/get-pip.py          -o get-pip310.py \
    && python3.6  get-pip36.py  && python3.6  -m pip install --no-cache-dir virtualenv pyyaml \
    && python3.8  get-pip38.py  && python3.8  -m pip install --no-cache-dir virtualenv pyyaml future \
    && python3.10 get-pip310.py && python3.10 -m pip install --no-cache-dir virtualenv pyyaml \
    && rm -f get-pip36.py get-pip38.py get-pip310.py

# ---------------------------------------------------------------------------
# 4b. python3.12 (build_helper.sh, cqm212) — altinstall only, no python3/
#     python alternative change; test/idle/tkinter/debug syms stripped.
# ---------------------------------------------------------------------------
RUN cd /tmp \
    && curl -fsSLO "https://www.python.org/ftp/python/${PYTHON312_VERSION}/Python-${PYTHON312_VERSION}.tgz" \
    && echo "${PYTHON312_SHA256}  Python-${PYTHON312_VERSION}.tgz" | sha256sum -c - \
    && tar -xf "Python-${PYTHON312_VERSION}.tgz" \
    && cd "Python-${PYTHON312_VERSION}" \
    && ./configure --prefix=/usr --enable-optimizations --with-ensurepip=install \
    && make -j"$(nproc)" && make altinstall \
    && cd /tmp && rm -rf "Python-${PYTHON312_VERSION}" "Python-${PYTHON312_VERSION}.tgz" \
    && rm -rf /usr/lib/python3.12/test /usr/lib/python3.12/idlelib \
              /usr/lib/python3.12/tkinter /usr/lib/python3.12/lib-dynload/_tkinter*.so \
              /usr/lib/python3.12/config-3.12-*/libpython3.12.a \
    && find /usr/lib/python3.12 -depth -name __pycache__ -exec rm -rf {} + \
    && strip --strip-unneeded /usr/bin/python3.12 /usr/lib/libpython3.12.so.1.0 \
             /usr/lib/python3.12/lib-dynload/*.so 2>/dev/null || true

# ---------------------------------------------------------------------------
# 5. Default python / python3 = 3.8.
#    This matches the CI host exactly. The old dev container had been switched
#    to 3.10 by hand at some point, so bare `python3` calls inside the vendor
#    build scripts ran a different interpreter locally than they did in CI.
#    Registered in auto mode with 3.8 at the highest priority, and asserted by
#    `cqmdev doctor`.
# ---------------------------------------------------------------------------
RUN update-alternatives --install /usr/bin/python  python  /usr/bin/python3.6  1 \
    && update-alternatives --install /usr/bin/python  python  /usr/bin/python3.10 2 \
    && update-alternatives --install /usr/bin/python  python  /usr/bin/python3.8  3 \
    && update-alternatives --install /usr/bin/python3 python3 /usr/bin/python3.10 2 \
    && update-alternatives --install /usr/bin/python3 python3 /usr/bin/python3.8  3 \
    && update-alternatives --auto python \
    && update-alternatives --auto python3

# ---------------------------------------------------------------------------
# 6. repo, dtc, rclone
#    dtc lands in both locations the build scripts look at: DTC_PATH points at
#    /pkg/qct/software/boottools, and some makefiles use /pkg/tools/dtc.
#    NOTE: these two paths live under /pkg but are NOT part of the proprietary
#    bundle — the runtime mounts overlay only qct/software/{HEXAGON_Tools,arm,
#    llvm}, sectools and prebuilts, leaving these in place.
# ---------------------------------------------------------------------------
RUN curl -fsSL "https://storage.googleapis.com/git-repo-downloads/repo-${REPO_VERSION}" -o /usr/bin/repo \
    && echo "${REPO_SHA256}  /usr/bin/repo" | sha256sum -c - \
    && chmod a+rx /usr/bin/repo

# dtc source vendored (not curl): git.kernel.org's snapshot URL returns 502
# often enough to fail most builds (4 of 5 on 2026-10-29). Same bytes as
# git.kernel.org/pub/scm/utils/dtc/dtc.git/snapshot/dtc-${DTC_VERSION}.tar.gz.
COPY vendor/dtc-${DTC_VERSION}.tar.gz /tmp/
RUN cd /tmp \
    && echo "${DTC_SHA256}  dtc-${DTC_VERSION}.tar.gz" | sha256sum -c - \
    && tar -xzf "dtc-${DTC_VERSION}.tar.gz" \
    && make -C "dtc-${DTC_VERSION}" -j"$(nproc)" NO_PYTHON=1 NO_VALGRIND=1 \
    && mkdir -p /pkg/tools/dtc /pkg/qct/software/boottools \
    && cp -a "dtc-${DTC_VERSION}"/. /pkg/tools/dtc/ \
    && cp -a "dtc-${DTC_VERSION}"/. /pkg/qct/software/boottools/ \
    && rm -rf "dtc-${DTC_VERSION}" "dtc-${DTC_VERSION}.tar.gz"

RUN cd /tmp \
    && curl -fsSLO "https://downloads.rclone.org/v${RCLONE_VERSION}/rclone-v${RCLONE_VERSION}-linux-amd64.zip" \
    && echo "${RCLONE_SHA256}  rclone-v${RCLONE_VERSION}-linux-amd64.zip" | sha256sum -c - \
    && unzip -q "rclone-v${RCLONE_VERSION}-linux-amd64.zip" \
    && install -m 0755 "rclone-v${RCLONE_VERSION}-linux-amd64/rclone" /usr/local/bin/rclone \
    && rm -rf "rclone-v${RCLONE_VERSION}-linux-amd64" "rclone-v${RCLONE_VERSION}-linux-amd64.zip"

# gh — release .deb pinned by sha256 (apt repo keeps only the latest). Used by
# cqm22x-setup --full to log in with a device code and pull the qcom bundle.
RUN cd /tmp \
    && curl -fsSLO "https://github.com/cli/cli/releases/download/v${GH_CLI_VERSION}/gh_${GH_CLI_VERSION}_linux_amd64.deb" \
    && echo "${GH_CLI_SHA256}  gh_${GH_CLI_VERSION}_linux_amd64.deb" | sha256sum -c - \
    && dpkg -i "gh_${GH_CLI_VERSION}_linux_amd64.deb" \
    && rm -f "gh_${GH_CLI_VERSION}_linux_amd64.deb"

# ---------------------------------------------------------------------------
# 6b. nanopb — small, unlicensed, baked in. Vendored (not curl): jpa.kapsi.fi
#     stalls mid-download from inside the build network.
# ---------------------------------------------------------------------------
COPY vendor/nanopb-${NANOPB_VERSION}-linux-x86.tar.gz /tmp/
RUN cd /tmp \
    && echo "${NANOPB_SHA256}  nanopb-${NANOPB_VERSION}-linux-x86.tar.gz" | sha256sum -c - \
    && mkdir -p /opt/nanopb \
    && tar -xzf "nanopb-${NANOPB_VERSION}-linux-x86.tar.gz" -C /opt/nanopb --strip-components=1 \
    && rm -f "nanopb-${NANOPB_VERSION}-linux-x86.tar.gz"
ENV NANOPB_DIR=/opt/nanopb

# ---------------------------------------------------------------------------
# 7. /bin/sh -> bash.
#    Both the old dev container and the CI host run bash as /bin/sh, and parts
#    of the vendor build rely on bashisms in `sh` scripts. Kept deliberately,
#    and asserted by doctor so it can never silently revert to dash.
# ---------------------------------------------------------------------------
RUN ln -sf /usr/bin/bash /usr/bin/sh && ln -sf /usr/bin/make /usr/bin/gmake

# ---------------------------------------------------------------------------
# 7b. AQ62 (SA525M, Yocto kirkstone + TelAF) host tools.
#     checkpolicy semodule-utils: TelAF SELinux modules; lz4 (lz4c): bitbake
#     HOSTTOOLS; libxml2-utils (xmllint): set_bb_env.sh; mtd-utils: ubinize;
#     openjdk-8: TelAF CommonAPI generator.
#     tar is held at 1.34+dfsg-1build3: the jammy-updates tar extracts with
#     openat2(), which kirkstone pseudo does not wrap (do_package breaks).
#     python2 bz2: update-util. LE.3.1 premirrors git://git.codelinaro.org
#     (port 9418, often blocked), so fetch it over https.
# ---------------------------------------------------------------------------
RUN apt-get update && apt-get install -y --no-install-recommends \
        checkpolicy semodule-utils lz4 libxml2-utils mtd-utils openjdk-8-jre-headless \
    && apt-get install -y --allow-downgrades --no-install-recommends tar=1.34+dfsg-1build3 \
    && apt-mark hold tar \
    && cd /tmp && apt-get download libpython2.7-stdlib && dpkg-deb -x libpython2.7-stdlib_*.deb x \
    && install -m 0644 x/usr/lib/python2.7/lib-dynload/bz2.x86_64-linux-gnu.so /usr/lib/python2.7/lib-dynload/bz2.so \
    && rm -rf /tmp/x /tmp/*.deb && apt-get clean && rm -rf /var/lib/apt/lists/*
RUN git config --system url."https://git.codelinaro.org/".insteadOf "git://git.codelinaro.org/"

# TelAF ifgen needs Jinja2 2.x (jinja2.ext.with_): LE.3.1 runs it with python3
# (3.8), LE.1.0 with python2.7 (no pip there: setuptools 44.1.1 for
# pkg_resources, the pure-python packages copied in). Downloads pinned by sha256.
RUN /usr/bin/python3 -m pip install --no-cache-dir jinja2==2.11.3 markupsafe==2.0.1 \
    && cd /tmp && P=https://files.pythonhosted.org/packages \
    && curl -fsSLo j.tgz $P/4f/e7/65300e6b32e69768ded990494809106f87da1d436418d5f1367ed3966fd7/Jinja2-2.11.3.tar.gz \
    && curl -fsSLo m.tgz $P/b9/2e/64db92e53b86efccfaea71321f597fa2e1b2bd3853d8ce658568f7a13094/MarkupSafe-1.1.1.tar.gz \
    && curl -fsSLo s.zip $P/b2/40/4e00501c204b457f10fe410da0c97537214b2265247bc9a5bc6edd55b9e4/setuptools-44.1.1.zip \
    && printf "%s\n" "a6d58433de0ae800347cab1fa3043cebbabe8baa9d29e668f1c768cb87a333c6  j.tgz" \
                     "29872e92839765e546828bb7754a68c418d927cd064fd4708fab9fe9c8bb116b  m.tgz" \
                     "c67aa55db532a0dadc4d2e20ba9961cbd3ccc84d544e9029699822542b5a476b  s.zip" | sha256sum -c --quiet - \
    && tar -xzf j.tgz && tar -xzf m.tgz && unzip -q s.zip \
    && (cd setuptools-44.1.1 && python2.7 setup.py -q install >/dev/null) \
    && cp -r Jinja2-2.11.3/src/jinja2 MarkupSafe-1.1.1/src/markupsafe /usr/lib/python2.7/site-packages/ \
    && python2.7 -m compileall -q -x async /usr/lib/python2.7/site-packages/jinja2 /usr/lib/python2.7/site-packages/markupsafe \
    && rm -rf /tmp/j.tgz /tmp/m.tgz /tmp/s.zip /tmp/Jinja2-2.11.3 /tmp/MarkupSafe-1.1.1 /tmp/setuptools-44.1.1 \
    && python2 -c "import bz2" && /usr/bin/python3 -c "import jinja2.ext; jinja2.ext.with_" \
    && python2.7 -c "import jinja2.ext, markupsafe, pkg_resources; jinja2.ext.with_"

# ---------------------------------------------------------------------------
# 8. Mount points and cache layout.
#    /pkg/kernel/prebuilts used to be a full 12 GB byte-for-byte copy of
#    /pkg/prebuilts sitting in the container's writable layer. It is a symlink
#    now — same content, 12 GB less disk, and it can never drift out of sync.
#
#    The openwrt-prebuilt-backup and yocto/* directories exist so that the
#    runtime mounts land on a path the image already owns. Which of them is
#    mounted depends on the product: cqm220-0/3 get the OpenWrt prebuilt cache,
#    cqm211 gets the Yocto one. Both stay empty in the image itself.
# ---------------------------------------------------------------------------
RUN mkdir -p /pkg/qct/software /pkg/sectools /pkg/prebuilts /pkg/kernel \
             /pkg/openwrt /pkg/openwrt-prebuilt-backup \
             /pkg/yocto/downloads /pkg/yocto/llvm-arm-toolchain-ship \
             /work /ccache \
    && ln -sfn /pkg/prebuilts /pkg/kernel/prebuilts \
    && chmod 0777 /pkg/openwrt /pkg/yocto/downloads /work /ccache

# sectools shim at the path the build scripts call ($(SEC_PATH)/sectools).
# Not the Qualcomm tool: it runs the sectools the SDK ships in its own tree, so
# an external install can sign ABL. An internal install mounts the qcom bundle
# over /pkg/sectools, which hides the shim.
COPY sectools-shim /pkg/sectools/v2/latest/Linux/sectools
RUN chmod 0755 /pkg/sectools/v2/latest/Linux/sectools

ENV CCACHE_DIR=/ccache \
    TERM=xterm-256color \
    CQM_BUILDENV=1

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY doctor.sh     /usr/local/bin/cqm-doctor
RUN chmod 0755 /usr/local/bin/entrypoint.sh /usr/local/bin/cqm-doctor

# Image provenance — filled in by CI, surfaced by `cqmdev doctor`.
ARG IMAGE_VERSION=dev
ARG IMAGE_REVISION=unknown
ENV CQM_IMAGE_VERSION=${IMAGE_VERSION} \
    CQM_IMAGE_REVISION=${IMAGE_REVISION}
LABEL org.opencontainers.image.title="Cavli build environment" \
      org.opencontainers.image.description="Build environment for cqm220, cqm211, cqm212 and aq62 firmware. No bundles, nothing proprietary." \
      org.opencontainers.image.source="https://github.com/cavli-wireless/docker" \
      org.opencontainers.image.version="${IMAGE_VERSION}" \
      org.opencontainers.image.revision="${IMAGE_REVISION}" \
      org.opencontainers.image.licenses="NOASSERTION"

# `docker run -v <dir>:/pkg` needs no other option: cavli-download fills <dir> with the image's own /pkg files
# (kept here, the mount hides them) plus the bundle. Only the cqm212 build reads OPENWRT_PREBUILT_CACHE_DIR.
RUN mkdir -p /opt/cavli && cp -a /pkg /opt/cavli/pkg-seed
COPY cavli-download /usr/local/bin/cavli-download
RUN chmod 0755 /usr/local/bin/cavli-download
ENV OPENWRT_PREBUILT_CACHE_DIR=/pkg/cqm212-openwrt-prebuilt
WORKDIR /work

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["bash", "-l"]
