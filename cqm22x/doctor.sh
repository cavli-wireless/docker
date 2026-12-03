#!/bin/bash
# cqm-doctor — assert this container matches the pinned build environment.
#
# Why this exists: the previous build container had been adjusted by hand over
# time until `python3` resolved to 3.10 locally while CI still ran 3.8, and the
# locale had drifted from en_US.UTF-8 to POSIX. Nothing failed loudly; the two
# environments just quietly compiled different things. Every value checked here
# is one that can change build output without producing an error.
#
# Exit 0 = environment matches. Exit 1 = drift, with the deltas listed.

set -uo pipefail

# ---- pinned contract -------------------------------------------------------
EXPECT_PYTHON3=3.8.12
EXPECT_PYTHON=3.8.12
EXPECT_PY27=2.7.18
EXPECT_PY36=3.6.9
EXPECT_PY38=3.8.12
EXPECT_PY310_MAJOR=3.10
EXPECT_GCC=10.5.0
EXPECT_LANG=en_US.UTF-8
# Compared by basename: on a merged-usr distro /bin/sh resolves to
# /usr/bin/bash, on others to /bin/bash. What matters is that it is bash and
# not dash — parts of the vendor build rely on bashisms in `sh` scripts.
EXPECT_SH=bash
EXPECT_DTC_VERSION="DTC 1.6.0"
EXPECT_GH_VERSION=2.101.0
# sha256 of the reference fixture compiled by dtc — verified byte-identical
# between dtc 1.6.0 and the 1.6.0-g183df9e9 build used on the CI host.
EXPECT_DTB_SHA=f97ab6a0c0a70458a18b83dcd2f86380aa46ba188fc5d5baaf6f5c435e20c2ed

pass=0; fail=0; warn=0
G=$'\e[32m'; R=$'\e[31m'; Y=$'\e[33m'; D=$'\e[2m'; N=$'\e[0m'
[[ -t 1 ]] || { G=""; R=""; Y=""; D=""; N=""; }

ok()   { printf "  ${G}PASS${N}  %-34s ${D}%s${N}\n" "$1" "${2:-}"; ((pass++)); }
bad()  { printf "  ${R}FAIL${N}  %-34s expected %s, got %s\n" "$1" "$2" "$3"; ((fail++)); }
note() { printf "  ${Y}WARN${N}  %-34s %s\n" "$1" "${2:-}"; ((warn++)); }

check() { # check <label> <expected> <actual>
    if [[ "$2" == "$3" ]]; then ok "$1" "$3"; else bad "$1" "$2" "$3"; fi
}

pyver() { "$1" -c 'import platform;print(platform.python_version())' 2>/dev/null || echo missing; }

# `docker exec` does not run the entrypoint, so the environment it exports is
# not available here. Read the bundle versions from the mounts instead.
if [[ -z "${CQM_BUNDLE_VERSION:-}" && -r /pkg/BUNDLE_VERSION ]]; then
    CQM_BUNDLE_VERSION="$(cat /pkg/BUNDLE_VERSION)"
fi
YOCTO_VERSION="$( [[ -r /pkg/YOCTO_VERSION ]] && cat /pkg/YOCTO_VERSION || echo "not mounted" )"
OPENWRT_VERSION="$( [[ -r /pkg/OPENWRT_VERSION ]] && cat /pkg/OPENWRT_VERSION || echo "not mounted" )"

# v2 (one container, several products) exports CQM_PRODUCTS (comma list);
# the older per-product flow exports plain CQM_PRODUCT.
# CQM_FULL (static -e, visible from `docker exec` too): customer install has
# no qcom bundle by design. Unset defaults to full (older/legacy containers).
CUSTOMER_MODE=no
[[ "${CQM_FULL:-1}" == 0 ]] && CUSTOMER_MODE=yes

check_product() {
local PRODUCT="$1"
# sdk = application-SDK container: OpenWrt packages only, no kernel, no abl
# signing, so the qcom bundle (and its dtc) is not expected there.
WANT_QCOM=yes WANT_BUILDROOT=no
case "$PRODUCT" in
    cqm211)  WANT_YOCTO=yes; WANT_OPENWRT=no;;
    # cqm212 mounts its own aarch64 cache at the same /pkg/openwrt-prebuilt-backup path.
    cqm212)  WANT_YOCTO=no;  WANT_OPENWRT=yes;;
    # aq62: apps build only (kernel + Yocto), no OpenWrt, no qcom tools.
    aq62)    WANT_YOCTO=yes; WANT_OPENWRT=no;  WANT_QCOM=no;;
    sdk)     WANT_YOCTO=no;  WANT_OPENWRT=yes; WANT_QCOM=no;;
    buildroot) WANT_YOCTO=no; WANT_OPENWRT=no; WANT_QCOM=no; WANT_BUILDROOT=yes;;
    *)       WANT_YOCTO=no;  WANT_OPENWRT=yes; WANT_BUILDROOT=yes;;
esac

echo
echo "cqm22x build environment check"
echo "  image     ${CQM_IMAGE_VERSION:-dev} (${CQM_IMAGE_REVISION:-unknown})"
echo "  product   $PRODUCT"
echo "  qcom      ${CQM_BUNDLE_VERSION:-none}"
[[ "$WANT_YOCTO"   == yes ]] && echo "  yocto     $YOCTO_VERSION"
[[ "$WANT_OPENWRT" == yes ]] && echo "  openwrt   $OPENWRT_VERSION"
echo

# ---- 1. interpreters -------------------------------------------------------
echo "interpreters"
check "python3 default"  "$EXPECT_PYTHON3"    "$(pyver python3)"
check "python default"   "$EXPECT_PYTHON"     "$(pyver python)"
check "python2.7"        "$EXPECT_PY27"       "$(pyver python2.7)"
check "python3.6"        "$EXPECT_PY36"       "$(pyver python3.6)"
check "python3.8"        "$EXPECT_PY38"       "$(pyver python3.8)"
p310="$(pyver python3.10)"
check "python3.10"       "$EXPECT_PY310_MAJOR" "${p310%.*}"
# cqm212 (Kobuk) build_helper.sh accepts PL_PY="python3.12 python3.11", but we
# only build 3.12 — not the default python3/python (stays 3.8).
v="3.12"
if command -v "python$v" >/dev/null 2>&1; then
    tmpv="$(mktemp -d)"
    if "python$v" -m venv "$tmpv/v" 2>/dev/null && "$tmpv/v/bin/pip" --version >/dev/null 2>&1; then
        ok "python$v venv+pip" "$("python$v" -c 'import platform;print(platform.python_version())')"
    else
        bad "python$v venv+pip" "venv creatable, pip working" "failed"
    fi
    rm -rf "$tmpv"
else
    bad "python$v" "present" "missing"
fi
if python3 -c 'import ctypes' 2>/dev/null; then ok "python3 _ctypes"; else bad "python3 _ctypes" "importable" "ImportError"; fi
# modem/meta build under python3.8 and import `past` (from the `future` package).
if python3.8 -c 'import past' 2>/dev/null; then ok "python3.8 past (future pkg)"; else bad "python3.8 past (future pkg)" "importable" "ModuleNotFoundError"; fi

# ---- 2. host compiler and shell -------------------------------------------
echo
echo "toolchain (host side)"
check "gcc"  "$EXPECT_GCC" "$(gcc -dumpfullversion 2>/dev/null || echo missing)"
check "g++"  "$EXPECT_GCC" "$(g++ -dumpfullversion 2>/dev/null || echo missing)"
check "/bin/sh"  "$EXPECT_SH" "$(basename "$(readlink -f /bin/sh 2>/dev/null || echo missing)")"
check "LANG"     "$EXPECT_LANG" "${LANG:-unset}"
# bitbake HOSTTOOLS (cqm211) — missing ones stop the yocto build before it starts
for t in chrpath cpio diffstat; do
    if command -v "$t" >/dev/null 2>&1; then ok "host tool" "$t"; else bad "host tool" "$t" "missing"; fi
done
# mkfs.ubifs (meta, all products) links against this.
if ldconfig -p | grep -q liblzo2.so.2; then ok "liblzo2.so.2"; else bad "liblzo2.so.2" "resolvable" "missing"; fi
# cqm212 packaging step shells out to zip.
if command -v zip >/dev/null 2>&1; then ok "host tool" "zip"; else bad "host tool" "zip" "missing"; fi
# cqm212 meta unpacks the wlan qcn9224 squashfs image via unsquash.py -> unsquashfs.
if command -v unsquashfs >/dev/null 2>&1; then ok "host tool" "unsquashfs"; else bad "host tool" "unsquashfs" "missing"; fi

# aq62 (Yocto kirkstone + TelAF) host tools, in the image since 1.1.7.
for t in lz4c xmllint ubinize checkmodule java; do
    if command -v "$t" >/dev/null 2>&1; then ok "host tool" "$t"; else bad "host tool" "$t" "missing"; fi
done
if python2 -c 'import bz2' 2>/dev/null; then ok "python2 bz2"; else bad "python2 bz2" "importable" "ImportError"; fi
if python3 -c 'import jinja2.ext; jinja2.ext.with_' 2>/dev/null; then ok "python3 jinja2 2.x"; else bad "python3 jinja2 2.x" "jinja2.ext.with_" "missing"; fi
if [[ "$(apt-mark showhold 2>/dev/null)" == *tar* ]]; then ok "tar held" "$(dpkg-query -W -f='${Version}' tar)"; else bad "tar held" "1.34+dfsg-1build3 on hold" "not held"; fi

if [[ -d /opt/nanopb ]]; then ok "nanopb" "/opt/nanopb"; else bad "nanopb" "/opt/nanopb" "missing"; fi
check "gh" "$EXPECT_GH_VERSION" "$(gh --version 2>/dev/null | head -1 | awk '{print $3}')"

# ---- 3. dtc: version and, more importantly, output ------------------------
echo
echo "device tree compiler"
dtc_bin=/pkg/qct/software/boottools/dtc
if [[ "$WANT_QCOM" == no ]]; then
    [[ "$PRODUCT" == buildroot ]] || note "dtc" "not needed for sdk (qcom bundle not mounted)"
elif [[ "$CUSTOMER_MODE" == yes ]]; then
    note "dtc" "not installed (customer install)"
elif [[ -x "$dtc_bin" ]]; then
    check "dtc version" "$EXPECT_DTC_VERSION" "$("$dtc_bin" --version 2>&1 | head -1 | sed 's/^Version: //')"
    tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
    cat > "$tmp/ref.dts" <<'DTS'
/dts-v1/;
/ {
	compatible = "cavli,cqm22x-buildenv-selftest";
	#address-cells = <2>;
	#size-cells = <2>;
	model = "dtc reference fixture";
	chosen { bootargs = "selftest"; };
	memory@80000000 {
		device_type = "memory";
		reg = <0x0 0x80000000 0x0 0x10000000>;
	};
	soc {
		#address-cells = <1>;
		#size-cells = <1>;
		ranges;
		ref0: node@1000 {
			compatible = "cavli,ref";
			reg = <0x1000 0x100>;
			str = "abc";
			bytes = [00 11 22 33];
			cells = <0xdeadbeef 1 2 3>;
		};
	};
};
DTS
    if "$dtc_bin" -I dts -O dtb -o "$tmp/ref.dtb" "$tmp/ref.dts" 2>/dev/null; then
        check "dtc output (fixture sha256)" "$EXPECT_DTB_SHA" "$(sha256sum "$tmp/ref.dtb" | cut -d' ' -f1)"
    else
        bad "dtc output (fixture sha256)" "compiles" "dtc failed"
    fi
else
    bad "dtc" "$dtc_bin executable" "missing"
fi

# ---- 4. qcom bundle — needed by every product except sdk ------------------
echo
echo "qcom bundle (/pkg)"
if [[ "$WANT_QCOM" == no ]]; then
    [[ "$PRODUCT" == buildroot ]] || note "qcom bundle" "not mounted by design: sdk builds packages only (no kernel/abl/modem)"
fi
if [[ "$WANT_QCOM" == yes && "$CUSTOMER_MODE" == yes ]]; then
    note "qcom bundle" "not installed (customer install) — modem/tz/boot builds need cavli-setup setup --internal"
fi
if [[ "$WANT_QCOM" == yes && "$CUSTOMER_MODE" == no ]]; then
for p in /pkg/qct/software/HEXAGON_Tools /pkg/qct/software/llvm/release/arm \
         /pkg/qct/software/arm/linaro-toolchain /pkg/sectools/v2/latest/Linux \
         /pkg/prebuilts/clang; do
    if [[ -d "$p" ]]; then ok "present" "$p"; else bad "present" "$p" "missing"; fi
done

if [[ -L /pkg/kernel/prebuilts && "$(readlink -f /pkg/kernel/prebuilts)" == "$(readlink -f /pkg/prebuilts)" ]]; then
    ok "kernel/prebuilts -> prebuilts" "symlink (saves 12 GB)"
else
    note "kernel/prebuilts" "not the expected symlink to /pkg/prebuilts"
fi

# Spot-check the bundle against the checksums it shipped with, rather than
# hardcoding hashes here — the bundle is versioned independently of the image.
if [[ -r /pkg/SHA256SUMS.spot ]]; then
    if (cd /pkg && sha256sum -c --quiet SHA256SUMS.spot) 2>/dev/null; then
        ok "bundle spot checksums" "$(wc -l < /pkg/SHA256SUMS.spot) files verified"
    else
        bad "bundle spot checksums" "match" "mismatch — bundle is corrupt or modified"
    fi
else
    note "bundle spot checksums" "/pkg/SHA256SUMS.spot not found; cannot verify integrity"
fi

# Check the paths that are actually bind-mounted, not their parent: /pkg/qct
# itself belongs to the image and is writable by design, while the licensed
# subtrees underneath it are mounted individually.
rw_mounts=()
for p in /pkg/qct/software/HEXAGON_Tools /pkg/qct/software/arm \
         /pkg/qct/software/llvm /pkg/sectools /pkg/prebuilts; do
    findmnt -no TARGET "$p" >/dev/null 2>&1 || continue   # not a mount at all
    findmnt -no OPTIONS "$p" 2>/dev/null | grep -qw ro || rw_mounts+=("$p")
done
if (( ${#rw_mounts[@]} == 0 )); then
    ok "bundle mounted read-only"
else
    note "bundle mount" "writable: ${rw_mounts[*]} — a build could mutate the shared toolchain"
fi
fi  # WANT_QCOM

# ---- 5. the product's own bundle ------------------------------------------
# Only one of these is mounted, and which one is the whole reason the toolchain
# is split into three archives. Checking for the wrong one would fail every
# container that is correctly set up for the other product line.
if [[ "$WANT_OPENWRT" == yes ]]; then
    echo
    echo "openwrt bundle ($PRODUCT)"
    ow_cache=/pkg/openwrt-prebuilt-backup
    [[ "$PRODUCT" == cqm212 ]] && ow_cache="${OPENWRT_PREBUILT_CACHE_DIR:-$ow_cache}"
    if [[ -d "$ow_cache" ]]; then
        # Without this the first app build compiles gcc/binutils/musl from
        # source — hours instead of an extract. It is not fatal, so it warns.
        n="$(ls -1 "$ow_cache"/*.tar.zst 2>/dev/null | wc -l)"
        if (( n > 0 )); then ok "prebuilt cache" "$n archive(s)"
        else note "prebuilt cache" "$ow_cache holds no .tar.zst"; fi
    else
        note "prebuilt cache" "not mounted — the first app build will compile tool/toolchain from scratch"
    fi
fi

if [[ "$PRODUCT" == cqm212 ]]; then
    if [[ -d /pkg/prebuilts-kobuk/clang ]]; then ok "kernel prebuilts" "/pkg/prebuilts-kobuk"
    else note "kernel prebuilts" "not mounted — the first kernel build syncs them from CodeLinaro"; fi
fi

if [[ "$WANT_YOCTO" == yes ]]; then
    echo
    echo "yocto bundle (cqm211)"
    if [[ -d /pkg/yocto/llvm-arm-toolchain-ship ]]; then
        ok "llvm-arm-toolchain-ship" "$(ls /pkg/yocto/llvm-arm-toolchain-ship | tr '\n' ' ')"
    else
        bad "llvm-arm-toolchain-ship" "present" "missing"
    fi
    # A prefilled DL_DIR is the point of this bundle; an empty one means every
    # recipe fetches from the network instead.
    n="$(ls -1 /pkg/yocto/downloads 2>/dev/null | wc -l)"
    if (( n > 100 )); then ok "download cache" "$n entries"
    else note "download cache" "only $n entries — bitbake will fetch from the network"; fi
fi

# Buildroot (cqm220-0/3): prebuilt toolchain + dl cache. Missing is fatal only
# for `cqm-doctor buildroot`; otherwise Buildroot builds/downloads them itself.
if [[ "$WANT_BUILDROOT" == yes ]]; then
    echo
    echo "buildroot bundle (/pkg/buildroot)"
    brmiss() { if [[ "$PRODUCT" == buildroot ]]; then bad "$1" "$2" "$3"; else note "$1" "$3"; fi; }
    br_gcc=/pkg/buildroot/toolchain/bin/arm-buildroot-linux-musleabihf-gcc
    if [[ -x "$br_gcc" ]]; then
        v="$("$br_gcc" -dumpversion 2>/dev/null)"
        if [[ -n "$v" ]]; then ok "toolchain gcc runs" "$v"; else bad "toolchain gcc runs" "runs" "fails"; fi
    else
        brmiss "toolchain" "present" "missing — Buildroot builds gcc itself"
    fi
    n="$(find /pkg/buildroot/dl -mindepth 2 -maxdepth 2 -type f ! -name .lock 2>/dev/null | wc -l)"
    if (( n > 50 )); then ok "dl cache" "$n files"
    else brmiss "dl cache" ">50 files" "only $n files — Buildroot will download"; fi
    for p in /pkg/buildroot/dl /pkg/buildroot/ccache; do
        if [[ -w "$p" ]]; then ok "writable" "$p"; else brmiss "writable" "$p" "$p not writable"; fi
    done
    for t in bc cpio; do
        if command -v "$t" >/dev/null; then ok "host tool $t"; else brmiss "host tool $t" "installed" "missing"; fi
    done
fi

# ---- 6. writable caches and workspace -------------------------------------
# v2 namespaces these per product (/ccache/<p>, /pkg/openwrt/<p>); the older
# per-product flow uses the bare paths. Check whichever this container has.
echo
echo "caches"
cache_paths=()
if [[ -d "/ccache/$PRODUCT" ]]; then cache_paths+=("/ccache/$PRODUCT")
elif [[ "$PRODUCT" != buildroot ]]; then cache_paths+=(/ccache); fi
[[ -d /work ]] && cache_paths+=(/work)
if [[ "$WANT_OPENWRT" == yes ]]; then
    if [[ -d "/pkg/openwrt/$PRODUCT" ]]; then cache_paths+=("/pkg/openwrt/$PRODUCT"); else cache_paths+=(/pkg/openwrt); fi
fi
# bitbake writes into DL_DIR whenever a recipe needs something the bundle did
# not carry, so this one has to be writable even though it ships prefilled.
[[ "$WANT_YOCTO" == yes ]] && cache_paths+=(/pkg/yocto/downloads)
for p in "${cache_paths[@]}"; do
    if [[ -w "$p" ]]; then ok "writable" "$p"; else bad "writable" "$p" "not writable"; fi
done
}  # check_product

# Product(s) to check: arg, else CQM_PRODUCT/CQM_PRODUCTS, else guess.
products=()
if [[ -n "${1:-}" ]]; then
    products=("$1")
elif [[ -n "${CQM_PRODUCT:-}" ]]; then
    products=("$CQM_PRODUCT")
elif [[ -n "${CQM_PRODUCTS:-}" ]]; then
    IFS=',' read -ra products <<< "$CQM_PRODUCTS"
elif [[ -d /pkg/yocto/llvm-arm-toolchain-ship ]]; then
    products=(cqm211)
else
    products=(cqm220-3)
fi

for product in "${products[@]}"; do
    check_product "$product"
done

# ---- 7. identity -----------------------------------------------------------
echo
echo "identity"
# Running as root means files written into the bind-mounted workspace come out
# root-owned on the host. `docker exec` bypasses the entrypoint that maps the
# caller's UID, so the caller has to pass --user; flag it if it did not.
if [[ "$(id -u)" -eq 0 ]]; then
    note "user" "running as root — build output would be root-owned on the host"
else
    ok "user" "$(id -un) uid=$(id -u) gid=$(id -g)"
fi
if sudo -n true 2>/dev/null; then ok "sudo" "passwordless"; else note "sudo" "unavailable; some vendor scripts call it"; fi

# ---- summary ---------------------------------------------------------------
echo
if (( fail )); then
    printf "${R}%d failed${N}, %d passed, %d warnings\n\n" "$fail" "$pass" "$warn"
    echo "This container will not reproduce CI builds. Do not ship binaries from it."
    exit 1
fi
printf "${G}all %d checks passed${N}%s\n\n" "$pass" "$( ((warn)) && printf ', %d warnings' "$warn")"
