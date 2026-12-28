#!/bin/bash
# Host test of scripts/check-data-epoch.sh: made-up package trees (.apk =
# tar.gz with a .PKGINFO), no key, no network, no docker. The parser of the
# declarations is tsx-data-epoch of tsx-linux-common (TSX_COMMON, a checkout;
# default ../tsx-linux-common next to this repository). Without it the test uses
# a small stand-in with the same output of "self" and prints a NOTE. CI has no
# checkout of tsx-linux-common, and a skipped part fails scripts/tests/run.sh.
set -uo pipefail
HERE=$(cd "$(dirname "$0")/.." && pwd)
REPO=$(cd "$HERE/.." && pwd)
C=$HERE/check-data-epoch.sh
COMMON=${TSX_COMMON:-$REPO/../tsx-linux-common}
TOOL=$COMMON/base/usr/local/sbin/tsx-data-epoch
N=0 F=0
ok() { echo "  ok: $*"; N=$((N + 1)); }
bad() { echo "  FAIL: $*"; F=$((F + 1)); }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
S=usr/local/share/tsx
D00='TSX_DATA_EPOCH_WRITE=0\nTSX_DATA_EPOCH_READ=0\n'
D01='TSX_DATA_EPOCH_WRITE=0\nTSX_DATA_EPOCH_READ=1\n'
D11='TSX_DATA_EPOCH_WRITE=1\nTSX_DATA_EPOCH_READ=1\n'
D10='TSX_DATA_EPOCH_WRITE=1\nTSX_DATA_EPOCH_READ=0\n'
# mkapk TREE CAT NAME VERSION [depend=X] [PATH=CONTENT]... (ARCH, default aarch64)
mkapk() {
	local tree=$1 cat=$2 n=$3 v=$4 d; shift 4
	d=$W/p.$n.$v.$RANDOM; mkdir -p "$d"
	printf 'pkgname = %s\npkgver = %s\n' "$n" "$v" > "$d/.PKGINFO"
	for x in "$@"; do
		case $x in depend=*) echo "depend = ${x#depend=}" >> "$d/.PKGINFO"; continue;; esac
		mkdir -p "$d/$(dirname "${x%%=*}")"
		case ${x#*=} in @tool) cp "$TOOL" "$d/${x%%=*}";; *) printf '%b' "${x#*=}" > "$d/${x%%=*}";; esac
	done
	mkdir -p "$tree/$cat/${ARCH:-aarch64}"
	(cd "$d" && tar -czf "$tree/$cat/${ARCH:-aarch64}/$n-$v.apk" .PKGINFO $(find . -type f ! -name .PKGINFO | sed 's|^\./||'))
}
check() { sh "$C" "$@" > "$W/out" 2>&1; echo $?; }
have_tool=1
if [ ! -f "$TOOL" ]; then
	echo "  NOTE: no tsx-data-epoch in $COMMON: the test uses the stand-in for its parser"
	TOOL=$W/stand-in
	cat > "$TOOL" <<'SH'
#!/bin/sh
# stand-in for "tsx-data-epoch self": COMPONENT WRITE READ for each declaration
[ "$1" = self ] || exit 2
D=$TSX_DATA_EPOCH_ROOT/usr/local/share/tsx
for f in "$D/data-epoch" "$D"/data-epoch.d/*; do
	[ -f "$f" ] || continue
	grep -v '^#' "$f" | grep -vxE 'TSX_DATA_EPOCH_(WRITE|READ)=[0-9]{1,4}' | grep -q . && { echo "$f: a bad line"; exit 1; }
	w=$(sed -n 's/^TSX_DATA_EPOCH_WRITE=//p' "$f") r=$(sed -n 's/^TSX_DATA_EPOCH_READ=//p' "$f")
	[ -n "$w" ] && [ -n "$r" ] || { echo "$f: WRITE or READ is missing"; exit 1; }
	[ "$r" -ge "$w" ] || { echo "$f: READ $r is below WRITE $w"; exit 1; }
	c=${f##*/}; [ "$c" != data-epoch ] || c=tsx
	echo "$c $w $r"
done
SH
fi
GATE='#!/bin/sh\n# tsx_board_data_epoch_peer\n'

# the published tree: tsx-base 0.3.13_pre20261118 (no declaration), uc-pxx-board 0.2.3 (none)
P=$W/pub; mkapk "$P" common tsx-base 0.3.13_pre20261118-r0 "usr/local/sbin/tsx-config=x"
mkapk "$P" uc-pxx uc-pxx-board 0.2.3-r0 "usr/local/lib/tsx/board.sh=x"

echo "== a good first release (every epoch 0)"
T1=$W/t1
mkapk "$T1" common tsx-base 0.3.13_pre20261122-r0 "usr/local/sbin/tsx-data-epoch=@tool" "$S/data-epoch=$D00"
mkapk "$T1" common tsx-autoupdate 0.3.13_pre20261122-r0 depend=tsx-base\>=0.3.13_pre20261122 "usr/local/sbin/tsx-autoupdate=$GATE"
mkapk "$T1" uc-pxx uc-pxx-board 0.2.4-r0 "$S/data-epoch.d/uc-pxx=$D00"
mkapk "$T1" common tsx-kiosk 0.3.13_pre20261122-r0 "usr/local/bin/kiosk-session=x"
[ "$(check "$T1" "$P")" = 0 ] && ok "OK: $(tail -n 1 "$W/out")" || bad "a good release: $(cat "$W/out")"
[ $have_tool = 1 ] && { grep -q 'the parser of tsx-data-epoch from the tree' "$W/out" && ok "the parser comes from the built tsx-base" || bad "no parser: $(cat "$W/out")"; }
[ "$(check "$T1")" = 0 ] && ok "without PUBLISHED: every component counts as never published (WRITE 0 is fine)" || bad "no PUBLISHED: $(cat "$W/out")"

echo "== rule 1: who may ship a declaration"
cp -r "$T1" "$W/t2"; mkapk "$W/t2" common tsx-kiosk 0.3.13_pre20261122-r0 "$S/data-epoch.d/tsx-kiosk=$D00"
[ "$(check "$W/t2" "$P")" = 1 ] && grep -q 'rule 1: tsx-kiosk .* only tsx-kiosk-board may' "$W/out" && ok "a non-board package with data-epoch.d/NAME fails" || bad "rule 1 (kiosk): $(cat "$W/out")"
cp -r "$T1" "$W/t3"; mkapk "$W/t3" uc-pxx uc-pxx-board 0.2.4-r0 "$S/data-epoch.d/other=$D00"
[ "$(check "$W/t3" "$P")" = 1 ] && grep -q 'only other-board may' "$W/out" && ok "a board package with another component's name fails" || bad "rule 1 (other): $(cat "$W/out")"
cp -r "$T1" "$W/t4"; mkapk "$W/t4" common libfoo 1.0-r0 "$S/data-epoch=$D00"
[ "$(check "$W/t4" "$P")" = 1 ] && grep -q 'only tsx-base may' "$W/out" && ok "a non-prefix package with the main declaration fails (it would escape the gate)" || bad "rule 1 (libfoo): $(cat "$W/out")"
cp -r "$T1" "$W/t5"; mkapk "$W/t5" common tsx-base 0.3.13_pre20261122-r0 "usr/local/sbin/tsx-data-epoch=@tool" "$S/data-epoch=$D00" "$S/data-epoch.d/sub/x=$D00"
[ "$(check "$W/t5" "$P")" = 1 ] && ok "a file below data-epoch.d/sub fails" || bad "rule 1 (sub): $(cat "$W/out")"

echo "== rule 2: listable, and the gate's parser"
cp -r "$T1" "$W/t6"; echo "no tar" > "$W/t6/common/aarch64/tsx-broken-1-r0.apk"
[ "$(check "$W/t6" "$P")" = 1 ] && grep -q 'rule 2: .*tsx-broken-1-r0.apk cannot be listed' "$W/out" && ok "an .apk that tar cannot list fails" || bad "rule 2 (list): $(cat "$W/out")"
if [ $have_tool = 1 ]; then
	cp -r "$T1" "$W/t7"; mkapk "$W/t7" uc-pxx uc-pxx-board 0.2.4-r0 "$S/data-epoch.d/uc-pxx=$D10"
	[ "$(check "$W/t7" "$P")" = 1 ] && grep -q 'rule 2: uc-pxx-board .*READ 0 is below WRITE 1' "$W/out" && ok "READ below WRITE fails (the gate's parser)" || bad "rule 2 (parse): $(cat "$W/out")"
	cp -r "$T1" "$W/t8"; mkapk "$W/t8" uc-pxx uc-pxx-board 0.2.4-r0 "$S/data-epoch.d/uc-pxx=TSX_DATA_EPOCH_WRITE=\"0\"\nTSX_DATA_EPOCH_READ=0\n"
	[ "$(check "$W/t8" "$P")" = 1 ] && ok "a quoted value fails (the gate's exact form)" || bad "rule 2 (quotes): $(cat "$W/out")"
fi

echo "== rule 3: the two-release rule"
T9=$W/t9; cp -r "$T1" "$T9"; mkapk "$T9" uc-pxx uc-pxx-board 0.2.4-r0 "$S/data-epoch.d/uc-pxx=$D11"
[ "$(check "$T9" "$P")" = 1 ] && grep -q 'component uc-pxx was never published and starts with WRITE 1' "$W/out" && ok "a new component with WRITE 1 fails" || bad "rule 3 (new): $(cat "$W/out")"
P2=$W/pub2; cp -r "$P" "$P2"; mkapk "$P2" uc-pxx uc-pxx-board 0.2.4-r0 "$S/data-epoch.d/uc-pxx=$D00"
cp -r "$T1" "$W/t10"; mkapk "$W/t10" uc-pxx uc-pxx-board 0.2.5-r0 "$S/data-epoch.d/uc-pxx=$D11"
[ "$(check "$W/t10" "$P2")" = 1 ] && grep -q 'WRITE 1 of uc-pxx is above every published READ (0)' "$W/out" && ok "WRITE and READ raised at once fails" || bad "rule 3 (both): $(cat "$W/out")"
cp -r "$T1" "$W/t11"; mkapk "$W/t11" uc-pxx uc-pxx-board 0.2.5-r0 "$S/data-epoch.d/uc-pxx=$D01"
[ "$(check "$W/t11" "$P2")" = 0 ] && ok "the READ step passes" || bad "rule 3 (READ step): $(cat "$W/out")"
P3=$W/pub3; cp -r "$P2" "$P3"; mkapk "$P3" uc-pxx uc-pxx-board 0.2.5-r0 "$S/data-epoch.d/uc-pxx=$D01"
cp -r "$T1" "$W/t12"; mkapk "$W/t12" uc-pxx uc-pxx-board 0.2.6-r0 "$S/data-epoch.d/uc-pxx=$D11"
[ "$(check "$W/t12" "$P3")" = 0 ] && ok "the WRITE step after a published READ step passes" || bad "rule 3 (WRITE step): $(cat "$W/out")"
cp -r "$T1" "$W/t13"; mkapk "$W/t13" uc-pxx uc-pxx-board 0.2.6-r0 "$S/data-epoch.d/uc-pxx=$D00"
[ "$(check "$W/t13" "$P3")" = 1 ] && grep -q 'READ 0 of uc-pxx is below the published READ 1' "$W/out" && ok "READ going down fails" || bad "rule 3 (down): $(cat "$W/out")"

echo "== rule 4: tsx-autoupdate with the gate depends on a tsx-base with the tool"
T14=$W/t14; mkapk "$T14" common tsx-base 0.3.13_pre20261122-r0 "$S/data-epoch=$D00"
mkapk "$T14" common tsx-autoupdate 0.3.13_pre20261122-r0 depend=tsx-base\>=0.3.13_pre20261122 "usr/local/sbin/tsx-autoupdate=$GATE"
[ "$(check "$T14" "$P")" = 1 ] && grep -q 'rule 4: .*no tsx-base 0.3.13_pre20261122 here ships usr/local/sbin/tsx-data-epoch' "$W/out" && ok "the floor's tsx-base has no tool: fails" || bad "rule 4 (no tool): $(cat "$W/out")"
T15=$W/t15; cp -r "$T1" "$T15"; mkapk "$T15" common tsx-autoupdate 0.3.13_pre20261122-r0 depend=tsx-base\>=0.3.13_pre20261113 "usr/local/sbin/tsx-autoupdate=$GATE"
[ "$(check "$T15" "$P")" = 1 ] && grep -q 'rule 4: .*tsx-base>=0.3.13_pre20261113' "$W/out" && ok "an old floor (tsx-base without the tool) fails" || bad "rule 4 (old floor): $(cat "$W/out")"
T16=$W/t16; cp -r "$T1" "$T16"; mkapk "$T16" common tsx-autoupdate 0.3.13_pre20261122-r0 "usr/local/sbin/tsx-autoupdate=$GATE"
[ "$(check "$T16" "$P")" = 1 ] && grep -q 'has the gate but no depend' "$W/out" && ok "no tsx-base depend: fails" || bad "rule 4 (no depend): $(cat "$W/out")"
T17=$W/t17; mkapk "$T17" common tsx-autoupdate 0.3.13_pre20261114-r0 depend=tsx-base\>=0.3.13_pre20261113 "usr/local/sbin/tsx-autoupdate=#!/bin/sh\n"
[ "$(check "$T17" "$P")" = 0 ] && ok "a tsx-autoupdate without the gate: rule 4 does not apply" || bad "rule 4 (old autoupdate): $(cat "$W/out")"
T18=$W/t18; mkapk "$T18" common tsx-base 0.3.13_pre20261130-r0 "usr/local/sbin/tsx-data-epoch=@tool" "$S/data-epoch=$D00"
cp "$T1"/common/aarch64/tsx-autoupdate-*.apk "$T18/common/aarch64/"
[ "$(check "$T18" "$T1")" = 0 ] && ok "a published tsx-autoupdate whose floor left the index: rule 4 does not check it again" || bad "rule 4 (published): $(cat "$W/out")"
[ "$(check "$T18" "$P")" = 1 ] && grep -q 'rule 4: ' "$W/out" && ok "the same tsx-autoupdate as a new package fails (its floor is below the first release with the tool)" || bad "rule 4 (new, floor missing): $(cat "$W/out")"

# Later releases of single packages. Testing keeps one version of each package:
# tsx-base went to 0.3.20 alone, then tsx-autoupdate goes on with its old floor.
first=$(sed -n 's/^FIRST_DATA_EPOCH=//p' "$C")
[ "$first" = 0.3.18 ] || echo "  NOTE: the first release with the tool is $first; the versions below stay as they are, and the test sets 0.3.18 in a copy"
mkdir -p "$W/s"; sed 's/^FIRST_DATA_EPOCH=.*/FIRST_DATA_EPOCH=0.3.18/' "$C" > "$W/s/check-data-epoch.sh"; cp "$HERE/channels.py" "$W/s/"
C0=$C C=$W/s/check-data-epoch.sh
# later TREE AUTOUPDATE FLOOR BASE TOOL: a tree with tsx-base BASE (TOOL yes or no) and tsx-autoupdate
later() {
	local t=$1 au=$2 fl=$3 b=$4 tool="usr/local/sbin/tsx-data-epoch=@tool"; [ "$5" = yes ] || tool="usr/local/sbin/tsx-config=x"
	mkapk "$t" common tsx-base "$b" "$tool" "$S/data-epoch=$D00"
	[ -z "$au" ] || mkapk "$t" common tsx-autoupdate "$au" depend=tsx-base\>="$fl" "usr/local/sbin/tsx-autoupdate=$GATE"
}
for fam in xx50:armv7 xx60:armv7 xx70:aarch64 uc-pxx:aarch64; do
	ARCH=${fam#*:} fam=${fam%%:*} L=$W/later-$fam
	case $fam in uc-pxx) bp=uc-pxx-board;; *) bp=tsx-$fam-board;; esac
	later "$L-0" 0.3.18-r0 0.3.18 0.3.18-r0 yes; mkapk "$L-0" $fam $bp 0.3.18-r0 usr/local/lib/tsx/board.sh=x
	later "$L-1" "" "" 0.3.20-r0 yes; cp "$L-0"/common/$ARCH/tsx-autoupdate-*.apk "$L-1/common/$ARCH/"; cp -r "$L-0/$fam" "$L-1/"
	[ "$(check "$L-1" "$L-0")" = 0 ] && ok "$fam: tsx-base 0.3.20 alone passes" || bad "$fam: tsx-base alone: $(cat "$W/out")"
	for v in 0.3.21-r0 0.3.18-r1; do
		later "$L-2-$v" $v 0.3.18 0.3.20-r0 yes; cp -r "$L-0/$fam" "$L-2-$v/"
		[ "$(check "$L-2-$v" "$L-1")" = 0 ] && ok "$fam: then tsx-autoupdate $v with the floor 0.3.18 passes" || bad "$fam: tsx-autoupdate $v: $(cat "$W/out")"
	done
done
ARCH=aarch64
# bad TEXT NAME AUTOUPDATE-FLOOR BASE TOOL
refuse() { later "$W/r-$2" 0.3.21-r0 "$3" "$4" "$5"; [ "$(check "$W/r-$2" "$P")" = 1 ] && grep -q 'rule 4: ' "$W/out" && ok "$1: refused" || bad "$1: $(cat "$W/out")"; }
refuse "the floor 0.3.17, below the first release" old 0.3.17 0.3.20-r0 yes
refuse "the floor 0.3.9 (not a text comparison)" old9 0.3.9 0.3.20-r0 yes
refuse "the floor 0.3.18_pre20261228, below 0.3.18" pre 0.3.18_pre20261228 0.3.20-r0 yes
refuse "the floor 0.3.19 whose tsx-base is here without the tool" notool 0.3.19 0.3.19-r0 no
refuse "the floor 0.3.18 and a newer tsx-base that lost the tool" lost 0.3.18 0.3.20-r0 no
refuse "the floor 0.3.22 above every tsx-base here" high 0.3.22 0.3.20-r0 yes
refuse "a floor that is not a version" junk x.y 0.3.20-r0 yes
C=$C0

echo "== usage"
[ "$(check)" = 2 ] && ok "no TREE: usage error" || bad "usage"
[ "$(check "$T1" "$W/missing")" = 2 ] && ok "a missing PUBLISHED: usage error" || bad "usage (published)"

echo "$N ok, $F failed"
[ "$F" -eq 0 ]
