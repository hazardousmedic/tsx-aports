#!/bin/sh
# Check the data epoch declarations of the built packages (tsx-linux-common
# docs/data-epoch.md). The install gate of tsx-autoupdate cannot see some
# release errors, and each one would hold back every update on every unit
# until a new publish; this lint refuses them before a publish.
#
#   scripts/check-data-epoch.sh TREE [PUBLISHED]
#
# TREE: the built packages (packages/v3.24: <category>/<arch>/*.apk).
# PUBLISHED: the packages already published (the same layout; optional). The
# two-release rule is checked against it; without it every component counts
# as never published.
# The rules:
#   1. Only tsx-base ships usr/local/share/tsx/data-epoch (the component tsx);
#      only the package NAME-board ships usr/local/share/tsx/data-epoch.d/NAME;
#      no package ships anything else below usr/local/share/tsx/data-epoch*.
#      (So every declaring package starts with tsx- or the family prefix, the
#      names that the gate inspects.)
#   2. Every .apk is listable by `tar -tzf` (busybox tar when there is one: the
#      gate reads the packages with it), and each declaration passes the gate's
#      own parser (tsx-data-epoch self of the newest tsx-base in TREE or
#      PUBLISHED that has the tool): READ >= WRITE, 0..9999, the two-line form.
#   3. The two-release rule against PUBLISHED, per component: READ never below
#      the highest published READ; a WRITE above the highest published WRITE
#      only up to the highest published READ (a release that raises WRITE and
#      READ at once can never pass the gate); a component that was never
#      published starts with WRITE 0. A package of TREE that PUBLISHED already
#      has (the same NAME-VERSION) is not checked by this rule.
#   4. A tsx-autoupdate with the data epoch gate (tsx_board_data_epoch_peer)
#      depends on tsx-base>=V, and tsx-base V ships usr/local/sbin/tsx-data-epoch.
#      If TREE or PUBLISHED has tsx-base V, its content decides. An index does
#      not keep every version (scripts/index.sh --keep). So if neither has it,
#      V must not be below the first release with the tool
#      (FIRST_DATA_EPOCH), and the trees must have a newer tsx-base, each
#      with the tool. A tsx-autoupdate that PUBLISHED already has is not
#      checked again.
# Exit 0: all rules hold. Exit 1: a rule failed (each failure is printed).
# Exit 2: a usage error.
set -u
TREE=${1:-}; PUB=${2:-}
[ -n "$TREE" ] && [ -d "$TREE" ] || { echo "usage: check-data-epoch.sh TREE [PUBLISHED]" >&2; exit 2; }
[ -z "$PUB" ] || [ -d "$PUB" ] || { echo "check-data-epoch: no folder $PUB" >&2; exit 2; }
S=usr/local/share/tsx
# The first tsx-linux-common release whose tsx-base has tsx-data-epoch.
# scripts/set-common-version.sh moves it while that release has no tag. After
# the release, this value never changes.
FIRST_DATA_EPOCH=0.3.18
HERE=$(cd "$(dirname "$0")" && pwd)
# below A B: A is an older version than B (apk order). A version that
# channels.py cannot read counts as older.
below() { c=$(python3 "$HERE/channels.py" compare "$1" "$2" 2>/dev/null) || return 0; [ "$c" = -1 ]; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0
bad() { echo "check-data-epoch: FAIL: $*"; fail=1; }
TAR=tar; command -v busybox >/dev/null 2>&1 && busybox tar --help >/dev/null 2>&1 && TAR="busybox tar"

# pkginfo APK KEY: the first value of KEY in .PKGINFO
pkginfo() { $TAR -xzOf "$1" .PKGINFO 2>/dev/null | sed -n "s/^$2 = //p" | head -n 1; }

# scan DIR TAG: for each .apk, "TAG NAME VERSION PATH" in $T/apks, its member list in $T/lists/
mkdir -p "$T/lists"
: > "$T/apks"
scan() {
	find "$1" -name '*.apk' -type f 2>/dev/null | sort | while IFS= read -r a; do
		k=$(printf '%s' "$a" | sha256sum | cut -c1-16)
		if ! $TAR -tzf "$a" > "$T/lists/$k" 2>/dev/null; then
			[ "$2" = new ] && echo "LISTFAIL $a" >> "$T/listfail"
			continue
		fi
		n=$(pkginfo "$a" pkgname); v=$(pkginfo "$a" pkgver)
		echo "$2 ${n:-?} ${v:-?} $k $a" >> "$T/apks"
	done
}
scan "$TREE" new
[ -z "$PUB" ] || scan "$PUB" pub
if [ -f "$T/listfail" ]; then
	while read -r _x a; do bad "rule 2: $a cannot be listed by $TAR -tzf"; done < "$T/listfail"
fi

# The gate's parser: tsx-data-epoch of the newest tsx-base that has it.
DE=
for a in $(awk '$2 == "tsx-base" { print $5 }' "$T/apks" | sort -r); do
	k=$(printf '%s' "$a" | sha256sum | cut -c1-16)
	if grep -qx 'usr/local/sbin/tsx-data-epoch' "$T/lists/$k"; then
		$TAR -xzOf "$a" usr/local/sbin/tsx-data-epoch > "$T/tsx-data-epoch" 2>/dev/null && DE=$T/tsx-data-epoch && break
	fi
done
[ -n "$DE" ] && echo "check-data-epoch: the parser of tsx-data-epoch from the tree" || echo "check-data-epoch: note: no tsx-base with tsx-data-epoch: rule 2 checks the listing only"

# The declarations: "TAG COMPONENT WRITE READ NAME VERSION" in $T/decls
: > "$T/decls"
while read -r tag n v k a; do
	grep -E "^(\./)?$S/data-epoch" "$T/lists/$k" | sed 's|^\./||' | while IFS= read -r m; do
		case $m in
		"$S/data-epoch") c=tsx; want=tsx-base;;
		"$S/data-epoch.d/") continue;;
		"$S/data-epoch.d/"*)
			c=${m#"$S/data-epoch.d/"}
			case $c in */*|.*|'') [ "$tag" = new ] && echo "BAD rule 1: $n $v ships $m" >> "$T/msgs"; continue;; esac
			want=$c-board;;
		*) [ "$tag" = new ] && echo "BAD rule 1: $n $v ships $m (only data-epoch and data-epoch.d/NAME)" >> "$T/msgs"; continue;;
		esac
		if [ "$n" != "$want" ]; then
			[ "$tag" = new ] && echo "BAD rule 1: $n $v ships $m; only $want may" >> "$T/msgs"
			continue
		fi
		# the declaration through the gate's parser (a root with only this file)
		r=$T/root.$k; rm -rf "$r"; mkdir -p "$r/$S/data-epoch.d"
		if [ "$c" = tsx ]; then f=$r/$S/data-epoch; else f=$r/$S/data-epoch.d/$c; fi
		$TAR -xzOf "$a" "$m" > "$f" 2>/dev/null || $TAR -xzOf "$a" "./$m" > "$f" 2>/dev/null
		if [ -n "$DE" ]; then
			line=$(TSX_DATA_EPOCH_ROOT=$r sh "$DE" self 2>&1) || { [ "$tag" = new ] && echo "BAD rule 2: $n $v: $m: $line" >> "$T/msgs"; continue; }
			set -- $line; w=$2 rd=$3
		else
			w=$(sed -n 's/^TSX_DATA_EPOCH_WRITE=//p' "$f"); rd=$(sed -n 's/^TSX_DATA_EPOCH_READ=//p' "$f")
		fi
		echo "$tag $c $w $rd $n $v" >> "$T/decls"
	done
done < "$T/apks"
[ -f "$T/msgs" ] && while IFS= read -r l; do bad "${l#BAD }"; done < "$T/msgs"

# rule 3: the two-release rule against the published declarations
for c in $(awk '$1 == "new" { print $2 }' "$T/decls" | sort -u); do
	pw=$(awk -v c="$c" '$1 == "pub" && $2 == c { if ($3 > m) m = $3; f = 1 } END { print f ? m + 0 : -1 }' "$T/decls")
	pr=$(awk -v c="$c" '$1 == "pub" && $2 == c { if ($4 > m) m = $4; f = 1 } END { print f ? m + 0 : -1 }' "$T/decls")
	awk -v c="$c" '$1 == "new" && $2 == c' "$T/decls" | while read -r _t _c w rd n v; do
		# a package of TREE that is already published (the same NAME-VERSION) is not new
		awk -v n="$n" -v v="$v" '$1 == "pub" && $2 == n && $3 == v { f = 1 } END { exit !f }' "$T/apks" && continue
		if [ "$pw" = -1 ]; then
			[ "$w" = 0 ] || echo "BAD rule 3: $n $v: component $c was never published and starts with WRITE $w (READ first: WRITE 0)" >> "$T/msgs3"
			continue
		fi
		[ "$rd" -ge "$pr" ] || echo "BAD rule 3: $n $v: READ $rd of $c is below the published READ $pr" >> "$T/msgs3"
		if [ "$w" -gt "$pw" ] && [ "$w" -gt "$pr" ]; then
			echo "BAD rule 3: $n $v: WRITE $w of $c is above every published READ ($pr): publish the READ step first" >> "$T/msgs3"
		fi
	done
	echo "check-data-epoch: $c: published WRITE $pw READ $pr (-1: never)"
done
[ -f "$T/msgs3" ] && while IFS= read -r l; do bad "${l#BAD }"; done < "$T/msgs3"

# rule 4: a tsx-autoupdate with the gate depends on a tsx-base with the tool
awk '$1 == "new" && $2 == "tsx-autoupdate" { print $3, $4, $5 }' "$T/apks" | while read -r v k a; do
	awk -v v="$v" '$1 == "pub" && $2 == "tsx-autoupdate" && $3 == v { f = 1 } END { exit !f }' "$T/apks" && continue
	$TAR -xzOf "$a" usr/local/sbin/tsx-autoupdate 2>/dev/null | grep -q tsx_board_data_epoch_peer || continue
	floor=$($TAR -xzOf "$a" .PKGINFO 2>/dev/null | sed -n 's/^depend = tsx-base>=//p' | head -n 1)
	if [ -z "$floor" ]; then echo "BAD rule 4: tsx-autoupdate $v has the gate but no depend tsx-base>=V" >> "$T/msgs4"; continue; fi
	hit=0 exact=0
	for b in $(awk -v f="$floor" '$2 == "tsx-base" && ($3 == f || index($3, f "-r") == 1) { print $4 }' "$T/apks"); do
		exact=1
		grep -qx 'usr/local/sbin/tsx-data-epoch' "$T/lists/$b" && hit=1
	done
	[ $hit = 0 ] || continue
	if [ $exact = 1 ] || below "$floor" "$FIRST_DATA_EPOCH"; then
		echo "BAD rule 4: tsx-autoupdate $v depends on tsx-base>=$floor, and no tsx-base $floor here ships usr/local/sbin/tsx-data-epoch" >> "$T/msgs4"
		continue
	fi
	# The tsx-base of the floor left the index. The newer ones must have the tool.
	awk '$2 == "tsx-base" { print $3, $4 }' "$T/apks" | sort -u > "$T/bases"
	newer=0
	while read -r bv b; do
		below "$bv" "$floor" && continue
		newer=1
		grep -qx 'usr/local/sbin/tsx-data-epoch' "$T/lists/$b" ||
			echo "BAD rule 4: tsx-autoupdate $v depends on tsx-base>=$floor, and tsx-base $bv has no usr/local/sbin/tsx-data-epoch" >> "$T/msgs4"
	done < "$T/bases"
	[ $newer = 1 ] || echo "BAD rule 4: tsx-autoupdate $v depends on tsx-base>=$floor, and there is no such tsx-base here" >> "$T/msgs4"
done
[ -f "$T/msgs4" ] && while IFS= read -r l; do bad "${l#BAD }"; done < "$T/msgs4"

if [ $fail = 0 ]; then echo "check-data-epoch: OK ($(grep -c '^new ' "$T/apks") packages, $(grep -c '^new ' "$T/decls") declarations)"; fi
exit $fail
