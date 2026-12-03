#!/bin/sh
# Build aic8800-dkms_<version>_all.deb from the package tree in ./aic8800.
#
# Usage: ./build-deb.sh [output-dir]
#
# Environment:
#   VERSION_SUFFIX  appended to the Version: from DEBIAN/control,
#                   e.g. "+git20261203.abc1234" (sorts above the plain version)
#
# Needs only dpkg-deb, so it runs on any architecture; the package itself is
# "Architecture: all" (the modules are compiled by dkms on the target system).

set -eu

here=$(cd "$(dirname "$0")" && pwd)
src="$here/aic8800"
out=${1:-$here/dist}
suffix=${VERSION_SUFFIX:-}

field() {
    sed -n "s/^$1: //p" "$src/DEBIAN/control"
}

pkg=$(field Package)
version="$(field Version)$suffix"

# The dkms name/version must agree everywhere, or install/removal breaks
dkms_name=$(sed -n 's/^PACKAGE_NAME="\(.*\)"/\1/p' "$src"/usr/src/*/dkms.conf)
dkms_version=$(sed -n 's/^PACKAGE_VERSION="\(.*\)"/\1/p' "$src"/usr/src/*/dkms.conf)
test -d "$src/usr/src/$dkms_name-$dkms_version" || {
    echo "dkms.conf ($dkms_name $dkms_version) does not match its directory name" >&2
    exit 1
}
for script in postinst prerm; do
    grep -q "^DKMS_VERSION=$dkms_version\$" "$src/DEBIAN/$script" || {
        echo "DEBIAN/$script: DKMS_VERSION does not match dkms.conf ($dkms_version)" >&2
        exit 1
    }
done

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
root="$stage/$pkg"
mkdir "$root"
cp -r "$src/DEBIAN" "$src/lib" "$src/usr" "$root/"

# Drop build leftovers and VCS files, in case the tree was built in place
find "$root" \( -name '*.o' -o -name '*.ko' -o -name '*.mod' -o -name '*.mod.c' \
    -o -name '*.cmd' -o -name 'modules.order' -o -name 'Module.symvers' \
    -o -name '.gitignore' \) -type f -delete

# Normalize permissions (git only tracks the executable bit)
find "$root" -type d -exec chmod 755 {} +
find "$root" -type f -exec chmod 644 {} +
chmod 755 "$root/DEBIAN/postinst" "$root/DEBIAN/postrm" "$root/DEBIAN/prerm" \
    "$root/usr/src/$dkms_name-$dkms_version/driverctl"

# Regenerate the metadata that depends on the file contents
(cd "$root" && find lib usr -type f -print0 | LC_ALL=C sort -z | xargs -0 md5sum) \
    >"$root/DEBIAN/md5sums"
size=$(du -sk --exclude=DEBIAN "$root" | cut -f1)
sed -i -e "s/^Version: .*/Version: $version/" \
    -e "s/^Installed-Size: .*/Installed-Size: $size/" "$root/DEBIAN/control"

mkdir -p "$out"
deb="$out/${pkg}_${version}_all.deb"
dpkg-deb --root-owner-group -Zxz --build "$root" "$deb" >/dev/null
echo "$deb"
