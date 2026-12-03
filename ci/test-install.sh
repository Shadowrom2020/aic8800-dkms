#!/bin/sh
# Install the dkms .deb on a Debian/Ubuntu system (normally a throwaway
# container) and check that the modules compile and install for every kernel
# whose headers are present.
#
# Usage: ci/test-install.sh path/to/aic8800-dkms_*.deb
#
# Environment:
#   HEADERS_PKG  kernel headers package(s) to install; default is the
#                distribution's metapackage for the native architecture

set -eu

deb=$(readlink -f "$1")
export DEBIAN_FRONTEND=noninteractive

arch=$(dpkg --print-architecture)
. /etc/os-release
if [ -z "${HEADERS_PKG:-}" ]; then
    case "$ID" in
    ubuntu) HEADERS_PKG=linux-headers-generic ;;
    *) HEADERS_PKG=linux-headers-$arch ;;
    esac
fi

echo "::group::Install kernel headers ($HEADERS_PKG) and the package"
apt-get update
# shellcheck disable=SC2086 # HEADERS_PKG may list several packages
apt-get install -y --no-install-recommends dkms kmod file $HEADERS_PKG
# Depending on the running (host) kernel, the postinst may or may not build
# anything here; the loop below builds for the installed headers explicitly.
apt-get install -y --no-install-recommends "$deb"
echo "::endgroup::"

name=$(sed -n 's/^PACKAGE_NAME="\(.*\)"/\1/p' /usr/src/aic8800-*/dkms.conf)
version=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' /usr/src/aic8800-*/dkms.conf)

tested=0
for build in /lib/modules/*/build; do
    test -e "$build/Makefile" || continue
    kver=$(basename "$(dirname "$build")")
    echo "::group::dkms install $name/$version for $kver ($arch)"
    if ! dkms install --force "$name/$version" -k "$kver"; then
        echo "::endgroup::"
        echo "::error::dkms build failed for kernel $kver ($arch)"
        cat "/var/lib/dkms/$name/$version/build/make.log" || true
        exit 1
    fi
    for mod in aic_load_fw aic8800_fdrv; do
        ko=$(find "/lib/modules/$kver/updates" -name "$mod.ko*" | head -n 1)
        test -n "$ko" || {
            echo "::error::$mod.ko was not installed for $kver"
            exit 1
        }
        modinfo "$ko" | grep -E '^(filename|vermagic|depends):'
    done
    echo "::endgroup::"
    tested=$((tested + 1))
done

test "$tested" -gt 0 || {
    echo "::error::no kernel headers found under /lib/modules, nothing was tested"
    exit 1
}
dkms status

echo "::group::Remove the package"
apt-get remove -y aic8800-dkms
test -z "$(dkms status "$name/$version")" || {
    echo "::error::dkms modules are still registered after removal"
    exit 1
}
echo "::endgroup::"
echo "OK: built and installed for $tested kernel(s) on $arch"
