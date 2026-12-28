#!/bin/sh
# Set the tsx-linux-common version of the recovery release in every place that
# names it.
#
#   scripts/set-common-version.sh VERSION     (for example 0.3.18 or 0.3.18_pre20261228)
#
# Nine common recipes hold a part of the recovery code (the gates of the
# services, the screen-only rescue mode, the data epoch). They get
# pkgver=VERSION, pkgrel=0 and an all-zero sum of the archive. tsx-autoupdate
# gets the depend tsx-base>=VERSION. uc-pxx-board and uc-pxx-boot-tools get
# _common_floor=VERSION-r0; a uc-pxx recipe without the recovery set has no
# floor and stays as it is. After the tag vVERSION exists, run abuild checksum
# for the nine recipes (README.md, "Source of the packages"). A recipe that has
# the version already keeps its sum and its pkgrel.
#
# A recipe cannot read the version from a shared file: scripts/take-recipes.sh
# takes only the recipe folders from the testing branch, and abuild sees one
# folder. scripts/tests/test-common-floor.sh checks that all places agree.
#
# scripts/check-data-epoch.sh names the first release with tsx-data-epoch
# (FIRST_DATA_EPOCH). While that release has no tag (tsx-base has its version
# and an all-zero sum), it moves with VERSION. Testing and promote runs use the
# scripts of main: a move after the scripts are on main must go there too.
#
# A later common release that changes only some of the nine packages does not
# need this script: the floor stays, and only those recipes get the new version.
set -eu
V=${1:?usage: set-common-version.sh VERSION}
TOP=$(cd "$(dirname "$0")/.." && pwd)
printf '%s\n' "$V" | grep -Eqx '[0-9]+(\.[0-9]+)+(_pre[0-9]+)?' || { echo "set-common-version: $V is not a version of tsx-linux-common (no v, no -r)" >&2; exit 1; }
GATED="tsx-base tsx-autoupdate tsx-rescue-ui tsx-kiosk tsx-idled tsx-ha tsx-sendspin tsx-panel-app tsx-sensors"
Z=$(printf '%0128d' 0)
E=$TOP/scripts/check-data-epoch.sh
first=$(sed -n 's/^FIRST_DATA_EPOCH=//p' "$E")
[ -n "$first" ] || { echo "set-common-version: no FIRST_DATA_EPOCH in $E" >&2; exit 1; }
if grep -qx "pkgver=$first" "$TOP/common/tsx-base/APKBUILD" && grep -q "^$Z  tsx-linux-common-" "$TOP/common/tsx-base/APKBUILD"; then
	sed -i "s/^FIRST_DATA_EPOCH=.*/FIRST_DATA_EPOCH=$V/" "$E"
fi
for p in $GATED; do
	a=$TOP/common/$p/APKBUILD
	[ -f "$a" ] || { echo "set-common-version: no $a" >&2; exit 1; }
	if ! grep -qx "pkgver=$V" "$a"; then
		sed -i -e "s/^pkgver=.*/pkgver=$V/" -e 's/^pkgrel=.*/pkgrel=0/' \
			-e "s/^[0-9a-f]\{128\}  tsx-linux-common-.*\.tar\.gz\$/$Z  tsx-linux-common-$V.tar.gz/" "$a"
	fi
	grep -qx "pkgver=$V" "$a" && grep -q "  tsx-linux-common-$V\.tar\.gz\$" "$a" || { echo "set-common-version: $a: the version or the sum line did not change" >&2; exit 1; }
done
a=$TOP/common/tsx-autoupdate/APKBUILD
sed -i "/^depends=/s/tsx-base>=[^ \"]*/tsx-base>=$V/" "$a"
grep -q "^depends=.*tsx-base>=$V[ \"]" "$a" || { echo "set-common-version: $a: no depend tsx-base>=$V" >&2; exit 1; }
floors=0
for p in uc-pxx-board uc-pxx-boot-tools; do
	a=$TOP/uc-pxx/$p/APKBUILD
	grep -q '^_common_floor=' "$a" 2>/dev/null || { echo "set-common-version: $p has no _common_floor (no recovery set): not changed"; continue; }
	sed -i "s/^_common_floor=.*/_common_floor=$V-r0/" "$a"
	grep -qx "_common_floor=$V-r0" "$a" || { echo "set-common-version: $a: the floor did not change" >&2; exit 1; }
	floors=$((floors + 1))
done
echo "set-common-version: $V in $(echo $GATED | wc -w) common recipes and $floors floors of uc-pxx, first data epoch release $(sed -n 's/^FIRST_DATA_EPOCH=//p' "$E")"
