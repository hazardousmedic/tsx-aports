#!/bin/sh
# Pack the recovery bundle of uc-pxx-boot-tools (0.3.0 and later):
# uc-pxx-recovery-bundle.tar.zst with the three reviewed static aarch64
# programs of the recovery set that abuild does not build.
#   uc-pxx-bootctl-rec       the A/B writer of the repair
#                            (tools/uc-pxx-bootctl-rec/build.sh of uc-pxx-linux)
#   uc-pxx-recovery-repair   the repair executor (ci/build-recovery-repair.sh of
#                            uc-pxx-installer, golang:1.27.2-alpine, --network none)
#   uc-pxx-recovery-refresh  the refresh executor (ci/build-recovery-refresh.sh)
# Each sha256 must be the pin of uc-pxx/uc-pxx-boot-tools/APKBUILD (the
# "rbundle:" lines of _pins), or the script stops. The members are in the
# folder recovery/ (abuild unpacks every archive of source= into srcdir; the
# tools bundle has CHECKSUMS.sha256 and SOURCE.txt at the top).
#
#   scripts/stage-uc-pxx-recovery.sh REC REPAIR REFRESH [NOTE]
#
# Nothing is compiled. Run it where the programs are (the build host), in the
# copy of this repository that scripts/build.sh builds from. NOTE is one line
# for SOURCE.txt (for example the commits of the programs). The script writes
# the bundle into uc-pxx/uc-pxx-boot-tools/dist/ and its sha512 into the
# recipe. The bundle is the asset of the tsx-aports release _rbundle_tag of
# the recipe (README.md "uc-pxx packages").
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
TOP=$(cd "$HERE/.." && pwd)
U="usage: stage-uc-pxx-recovery.sh REC REPAIR REFRESH [NOTE]"
REC=${1:?$U}
REPAIR=${2:?$U}
REFRESH=${3:?$U}
NOTE=${4:-}
BUNDLE=uc-pxx-recovery-bundle.tar.zst
R=$TOP/uc-pxx/uc-pxx-boot-tools/APKBUILD
pin() { awk -v n="rbundle:$1" '$2 == n { print $1 }' "$R"; }
# a static aarch64 ELF: magic, 64-bit, little-endian, e_machine 183 (0xb7)
is_arm64() {
	[ "$(od -An -tx1 -N6 "$1" | tr -d ' \n')" = 7f454c460201 ] &&
		[ "$(od -An -tx1 -j18 -N2 "$1" | tr -d ' \n')" = b700 ]
}
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$W/b/recovery"
for x in "uc-pxx-bootctl-rec:$REC" "uc-pxx-recovery-repair:$REPAIR" "uc-pxx-recovery-refresh:$REFRESH"; do
	n=${x%%:*} f=${x#*:}
	[ -f "$f" ] || { echo "stage-uc-pxx-recovery.sh: no file $f" >&2; exit 1; }
	is_arm64 "$f" || { echo "stage-uc-pxx-recovery.sh: $f is not an aarch64 ELF program" >&2; exit 1; }
	p=$(pin "$n")
	[ ${#p} = 64 ] || { echo "stage-uc-pxx-recovery.sh: no pin of $n in $R" >&2; exit 1; }
	g=$(sha256sum "$f" | cut -d' ' -f1)
	[ "$g" = "$p" ] || { echo "stage-uc-pxx-recovery.sh: $f has sha256 $g, the pin of $n is $p. Not staged." >&2; exit 1; }
	echo "$n: sha256 $g (the pin of uc-pxx-boot-tools/APKBUILD)"
	cp "$f" "$W/b/recovery/$n"
done
chmod 755 "$W/b/recovery/uc-pxx-bootctl-rec" "$W/b/recovery/uc-pxx-recovery-repair" "$W/b/recovery/uc-pxx-recovery-refresh"
printf '%s\n' "${NOTE:-no note}" > "$W/b/recovery/SOURCE.txt"
(cd "$W/b/recovery" && sha256sum uc-pxx-bootctl-rec uc-pxx-recovery-repair uc-pxx-recovery-refresh SOURCE.txt > CHECKSUMS.sha256)
cat "$W/b/recovery/CHECKSUMS.sha256"
# The same input gives the same bundle: names in order, fixed time and owner.
(cd "$W/b" && tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner -cf - recovery) | zstd -q -19 > "$W/$BUNDLE"
SUM=$(sha512sum "$W/$BUNDLE" | cut -d' ' -f1)
mkdir -p "$TOP/uc-pxx/uc-pxx-boot-tools/dist"
install -m 644 "$W/$BUNDLE" "$TOP/uc-pxx/uc-pxx-boot-tools/dist/$BUNDLE"
sed -i "s/^[0-9a-f]\{128\}  $BUNDLE\$/$SUM  $BUNDLE/" "$R"
grep -q "^$SUM  $BUNDLE\$" "$R" || { echo "stage-uc-pxx-recovery.sh: no sha512sums line for $BUNDLE in $R" >&2; exit 1; }
echo "$SUM  $BUNDLE"
