#!/bin/bash
# Host test of the common floor of the uc-pxx recovery set:
#   1. the recipes of this branch agree (nine common recipes, uc-pxx-board,
#      uc-pxx-boot-tools), and each gated package has its floor
#   2. scripts/set-common-version.sh in a copy
#      A branch without the recovery set (main has no uc-pxx recipes, and the
#      common recipes can go to testing first) has no floor: parts 1 and 2
#      print a NOTE. A uc-pxx-boot-tools recipe from 0.3.0 on has the set.
#   3. scripts/check-common-floor.py on made-up indexes
#   4. scripts/assemble-site.sh runs the check before the manifest
# No key, no network, no docker.
set -uo pipefail
export PYTHONDONTWRITEBYTECODE=1
REPO=$(cd "$(dirname "$0")/../.." && pwd)
C=$REPO/scripts/check-common-floor.py
N=0 F=0
ok() { echo "  ok: $*"; N=$((N + 1)); }
bad() { echo "  FAIL: $*"; F=$((F + 1)); }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
GATED="tsx-base tsx-autoupdate tsx-rescue-ui tsx-kiosk tsx-idled tsx-ha tsx-sendspin tsx-panel-app tsx-sensors"
OPT="tsx-kiosk tsx-idled tsx-ha tsx-sendspin tsx-panel-app tsx-sensors"
# var TOP PKGDIR NAME: a variable of a recipe
var() { (set +eu; startdir=$1/$2 srcdir=/s pkgdir=/p; . "$1/$2/APKBUILD" >/dev/null 2>&1; eval "echo \$$3"); }
vcmp() { "$REPO/scripts/channels.py" compare "$1" "$2"; }

# agree TOP: the reasons why the recipes below TOP do not agree (nothing: they do)
agree() {
	local t=$1 fl p d bd td
	fl=$(var "$t" uc-pxx/uc-pxx-board _common_floor)
	[ -n "$fl" ] || { echo "uc-pxx-board has no _common_floor"; return; }
	[ "$(var "$t" uc-pxx/uc-pxx-boot-tools _common_floor)" = "$fl" ] || echo "uc-pxx-boot-tools has another _common_floor"
	bd=" $(var "$t" uc-pxx/uc-pxx-board depends) " td=" $(var "$t" uc-pxx/uc-pxx-boot-tools depends) "
	for p in $GATED; do
		d=$(var "$t" common/$p pkgver)-r$(var "$t" common/$p pkgrel)
		[ "$(vcmp "$d" "$fl")" != -1 ] || echo "$p is $d, below the floor $fl"
	done
	for p in $OPT; do case $bd in *" !$p<$fl "*) ;; *) echo "uc-pxx-board has no !$p<$fl";; esac; done
	for p in tsx-base tsx-autoupdate; do case $bd in *" $p>=$fl "*) ;; *) echo "uc-pxx-board has no $p>=$fl";; esac; done
	case $td in *" tsx-rescue-ui>=$fl "*) ;; *) echo "uc-pxx-boot-tools has no tsx-rescue-ui>=$fl";; esac
	d=$(var "$t" common/tsx-autoupdate depends | tr ' ' '\n' | sed -n 's/^tsx-base>=//p')
	[ -n "$d" ] && [ "$(vcmp "$d" "${fl%-r*}")" != -1 ] || echo "tsx-autoupdate: tsx-base>=$d is below the floor"
	d=$(sed -n 's/^FIRST_DATA_EPOCH=//p' "$t/scripts/check-data-epoch.sh")
	[ -n "$d" ] && [ "$(vcmp "$d" "${fl%-r*}")" != 1 ] || echo "check-data-epoch.sh: FIRST_DATA_EPOCH=$d is above the floor"
}
first() { sed -n 's/^FIRST_DATA_EPOCH=//p' "$W/top/scripts/check-data-epoch.sh"; }
# has_set TOP: the recipes below TOP have the recovery set
has_set() {
	local v
	[ -f "$1/uc-pxx/uc-pxx-board/APKBUILD" ] && [ -f "$1/uc-pxx/uc-pxx-boot-tools/APKBUILD" ] || return 1
	grep -q '^_common_floor=' "$1/uc-pxx/uc-pxx-board/APKBUILD" "$1/uc-pxx/uc-pxx-boot-tools/APKBUILD" && return 0
	v=$(var "$1" uc-pxx/uc-pxx-boot-tools pkgver); [ -n "$v" ] && [ "$(vcmp "$v" 0.3.0)" != -1 ]
}

if has_set "$REPO"; then
echo "== 1. the recipes"
O=$(agree "$REPO"); [ -z "$O" ] && ok "nine common recipes at or above the floor $(var "$REPO" uc-pxx/uc-pxx-board _common_floor), and each has its floor" || bad "$O"

echo "== 2. set-common-version.sh"
mkdir -p "$W/top/scripts"; cp -r "$REPO/common" "$REPO/uc-pxx" "$W/top/"; cp "$REPO/scripts/set-common-version.sh" "$REPO/scripts/check-data-epoch.sh" "$W/top/scripts/"
SV=$W/top/scripts/set-common-version.sh
# The state before the tag, whatever this branch has: the sum of tsx-base is zeros.
sed -i 's/^[0-9a-f]\{128\}  tsx-linux/'"$(printf '0%.0s' $(seq 128))"'  tsx-linux/' "$W/top/common/tsx-base/APKBUILD"
sed -i "s/^FIRST_DATA_EPOCH=.*/FIRST_DATA_EPOCH=$(var "$W/top" common/tsx-base pkgver)/" "$W/top/scripts/check-data-epoch.sh"
sh "$SV" 0.3.99 >/dev/null 2>&1 && [ -z "$(agree "$W/top")" ] && [ "$(var "$W/top" common/tsx-kiosk pkgver)" = 0.3.99 ] && [ "$(first)" = 0.3.99 ] && ok "0.3.99 in all places, also the first release with the data epoch tool (it has no tag)" || bad "0.3.99: $(agree "$W/top")"
n=$(grep -l "^0\{128\}  tsx-linux-common-0\.3\.99\.tar\.gz\$" "$W"/top/common/*/APKBUILD | wc -l)
[ "$n" = 9 ] && ok "nine all-zero sums with the new file name" || bad "$n zero sums"
[ "$(cd "$W/top" && for f in common/*/APKBUILD; do cmp -s "$f" "$REPO/$f" || echo x; done | wc -l)" = 9 ] && ok "no other common recipe changed" || bad "another number of changed common recipes"
sed -i 's/^0\{128\}  tsx-linux/'"$(printf 'a%.0s' $(seq 128))"'  tsx-linux/' "$W/top/common/tsx-base/APKBUILD"; sed -i 's/^pkgrel=.*/pkgrel=2/' "$W/top/common/tsx-base/APKBUILD"
sh "$SV" 0.3.99 >/dev/null 2>&1; grep -q '^aaaa' "$W/top/common/tsx-base/APKBUILD" && grep -qx 'pkgrel=2' "$W/top/common/tsx-base/APKBUILD" && ok "the same version again keeps a sum and a pkgrel" || bad "a second run changed a recipe that had the version"
sh "$SV" 0.3.100 >/dev/null 2>&1 && [ -z "$(agree "$W/top")" ] && [ "$(first)" = 0.3.99 ] && ok "after the tag (a real sum), the first release stays 0.3.99 when the floor goes to 0.3.100" || bad "0.3.100: first $(first), $(agree "$W/top")"
sed -i 's/^FIRST_DATA_EPOCH=.*/FIRST_DATA_EPOCH=0.3.100/' "$W/top/scripts/check-data-epoch.sh"
sh "$SV" 0.3.99_pre20261228 >/dev/null 2>&1 && [ -z "$(agree "$W/top")" ] && [ "$(first)" = 0.3.99_pre20261228 ] && ok "a _pre version: the floor names that exact version" || bad "_pre: $(agree "$W/top")"
for v in v0.3.18 0.3.18-r0 '' '0.3.18 x' 0.3.18.; do sh "$SV" "$v" >/dev/null 2>&1 && bad "accepted '$v'"; done; ok "a tag name, a -r and an empty version are refused"
sed -i 's/^pkgver=.*/pkgver=0.3.17/' "$W/top/common/tsx-ha/APKBUILD"; [ "$(agree "$W/top" | grep -c .)" = 1 ] && ok "test 1 sees one forgotten recipe" || bad "one forgotten recipe: $(agree "$W/top")"
sed -i 's/^pkgver=.*/pkgver=0.2.4/; /^_common_floor=/d' "$W/top/uc-pxx/uc-pxx-boot-tools/APKBUILD"; sed -i '/^_common_floor=/d' "$W/top/uc-pxx/uc-pxx-board/APKBUILD"
has_set "$W/top" && bad "uc-pxx recipes of 0.2.4 count as a recovery set" || ok "uc-pxx recipes without the recovery set: no floor to check"
sh "$SV" 0.3.101 2>/dev/null | grep -q '9 common recipes and 0 floors' && ok "set-common-version.sh sets the common recipes alone" || bad "set-common-version.sh without the uc-pxx floors"
sed -i 's/^pkgver=.*/pkgver=0.3.2/' "$W/top/uc-pxx/uc-pxx-boot-tools/APKBUILD"
has_set "$W/top" && [ -n "$(agree "$W/top")" ] && ok "a recovery set that lost its _common_floor is found" || bad "a recovery set without _common_floor passes"
else
	echo "  NOTE: no recipe of the uc-pxx recovery set on this branch: only parts 3 and 4 run"
fi

echo "== 3. check-common-floor.py"
# tree NAME; add NAME CAT ARCH PKG VERSION [DEPENDS]; index NAME
add() { mkdir -p "$W/$1/$2/$3"; printf 'P:%s\nV:%s\nD:%s\n\n' "$4" "$5" "${6:-}" >> "$W/$1/$2/$3/APKINDEX"; }
index() { find "$W/$1" -name APKINDEX | while read -r f; do tar -czf "$f.tar.gz" -C "${f%/*}" APKINDEX; done; }
run() { OUT=$("$C" "$@" 2>&1); }
FL=0.3.18-r0
BD="iw tsx-autoupdate>=$FL tsx-base>=$FL uc-pxx-boot-tools>=0.3.2-r0"; for p in $OPT; do BD="$BD !$p<$FL"; done
BT="busybox tsx-rescue-ui>=$FL !uc-pxx-board<0.3.2-r0"
# full NAME [PKG=VERSION|PKG=-]...: a whole tree with changes (-: the package is missing)
full() {
	local t=$1 p v x; shift
	for p in $GATED; do v=0.3.18-r0; for x in "$@"; do [ "${x%%=*}" != $p ] || v=${x#*=}; done; [ "$v" = - ] || add "$t" common aarch64 $p "$v"; done
	add "$t" uc-pxx aarch64 uc-pxx-board 0.3.2-r0 "$BD"; add "$t" uc-pxx aarch64 uc-pxx-boot-tools 0.3.2-r0 "$BT"
}
full good; index good; run "$W/good" && grep -q 'recovery set, tsx-base 0.3.18-r0' <<<"$OUT" && ok "all nine at the floor: OK" || bad "good: $OUT"
for p in $GATED; do
	full "old-$p" $p=0.3.17-r0; index "old-$p"
	run "$W/old-$p" && bad "$p at 0.3.17 passed" || { grep -q "the newest $p is 0.3.17-r0" <<<"$OUT" && ok "$p forgotten at 0.3.17: refused" || bad "$p: $OUT"; }
	full "no-$p" $p=-; index "no-$p"
	run "$W/no-$p" && bad "no $p passed" || { grep -q "without $p" <<<"$OUT" && ok "$p missing: refused" || bad "no $p: $OUT"; }
done
full new tsx-kiosk=0.3.20-r1 tsx-idled=0.3.19-r0; index new; run "$W/new" && ok "a later release of some packages: OK" || bad "newer: $OUT"
full pre tsx-kiosk=0.3.18_pre20261228-r0; index pre; run "$W/pre" && bad "a _pre below the floor passed" || ok "0.3.18_pre20261228 is below 0.3.18: refused"
full two; add two common aarch64 tsx-kiosk 0.3.9-r0; add two uc-pxx aarch64 uc-pxx-board 0.2.4-r0 "tsx-base>=0.3.12"; index two
run "$W/two" && ok "older versions next to the new ones: only the newest counts (0.3.9 < 0.3.18)" || bad "two versions: $OUT"
full nofloor; index nofloor; sed -i 's/ !tsx-ha<[^ ]*//' "$W/nofloor/uc-pxx/aarch64/APKINDEX"; index nofloor
run "$W/nofloor" && bad "a board without the conflict of tsx-ha passed" || { grep -q 'has a floor for tsx-ha' <<<"$OUT" && ok "a board that lost one conflict: refused" || bad "nofloor: $OUT"; }
full oldboard; sed -i 's/^V:0.3.2-r0/V:0.3.1-r0/' "$W/oldboard/uc-pxx/aarch64/APKINDEX"; index oldboard
run "$W/oldboard" && bad "boot-tools and board that refuse each other passed" || ok "the versions of the board and the boot tools do not fit: refused"
add plain common aarch64 tsx-base 0.3.17-r0; add plain uc-pxx aarch64 uc-pxx-board 0.2.4-r0 "tsx-base>=0.3.12 uc-pxx-boot-tools>=0.1.0-r2"; add plain uc-pxx aarch64 uc-pxx-boot-tools 0.2.4-r1 "python3"; index plain
run "$W/plain" && grep -q 'no recovery set' <<<"$OUT" && ok "the uc-pxx packages of today (no recovery set): OK" || bad "plain: $OUT"
add fam common armv7 tsx-base 0.3.17-r0; add fam xx60 armv7 tsx-xx60-board 0.3.17-r0 "tsx-base>=0.3.17"; index fam
run "$W/fam" && ok "a tree without uc-pxx: OK" || bad "family: $OUT"
# tsx-autoupdate without its tsx-base (a promote of one package), for every family
for fa in xx50:armv7 xx60:armv7 xx70:aarch64 uc-pxx:aarch64; do
	f=${fa%%:*} a=${fa#*:}; case $f in uc-pxx) b=uc-pxx-board;; *) b=tsx-$f-board;; esac
	for v in 0.3.15 0.3.18; do
		add "au-$f-$v" common $a tsx-autoupdate 0.3.18-r0 "tsx-base>=0.3.18 curl"; add "au-$f-$v" common $a tsx-base $v-r0; add "au-$f-$v" $f $a $b 0.2.4-r0 "tsx-base>=0.3.12"; index "au-$f-$v"
	done
	run "$W/au-$f-0.3.15" && bad "$f: tsx-autoupdate 0.3.18 with tsx-base 0.3.15 passed" || { grep -q "$a: tsx-autoupdate-0.3.18-r0 has tsx-base>=0.3.18, and the newest tsx-base is 0.3.15-r0" <<<"$OUT" && ok "$f: tsx-autoupdate 0.3.18 with tsx-base 0.3.15: refused" || bad "$f: $OUT"; }
	run "$W/au-$f-0.3.18" && ok "$f: tsx-autoupdate with its tsx-base: OK" || bad "$f: $OUT"
done
full arch; add arch common armv7 tsx-kiosk 0.3.17-r0; index arch; run "$W/arch" && ok "an old armv7 package does not count for aarch64" || bad "arch: $OUT"
run "$W/good" "$W/old-tsx-ha" && bad "a bad second tree passed" || ok "each tree is checked"
mkdir -p "$W/noidx/common/aarch64"; : > "$W/noidx/common/aarch64/a-1-r0.apk"; run "$W/noidx" && bad "packages without an index passed" || ok "packages without an index: refused"
cp -r "$W/good" "$W/junk"; echo x > "$W/junk/common/aarch64/APKINDEX.tar.gz"; run "$W/junk" && bad "a bad index passed" || ok "an index that cannot be read: refused"
run "$W/none" && bad "a missing tree passed" || ok "a missing tree: refused"
"$C" >/dev/null 2>&1; [ $? = 2 ] && ok "no argument: usage" || bad "usage"

echo "== 4. the publish"
a=$(grep -n '^"$HERE/check-common-floor.py"' "$REPO/scripts/assemble-site.sh" | cut -d: -f1); m=$(grep -n 'manifest.py" make' "$REPO/scripts/assemble-site.sh" | cut -d: -f1)
[ -n "$a" ] && [ -n "$m" ] && [ "$a" -lt "$m" ] && ok "assemble-site.sh checks the floors before it makes the manifest" || bad "assemble-site.sh does not run the check"
grep -q '^	sh "$HERE/check-data-epoch.sh" "$WORK/stable" "$WORK/stable-before"$' "$REPO/scripts/assemble-site.sh" && ok "a promote checks the data epoch against the stable tree before it" || bad "a promote does not check the data epoch"

echo "== $N ok, $F failed"
[ $F = 0 ] && echo PASS test-common-floor || { echo FAIL test-common-floor; exit 1; }
