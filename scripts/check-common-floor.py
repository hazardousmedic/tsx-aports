#!/usr/bin/env python3
"""check-common-floor.py: check that the common packages of a tree fit together.

  scripts/check-common-floor.py TREE...
  TREE: a tree with indexes (<category>/<arch>/APKINDEX.tar.gz), for example
        repo/v3.24 or repo/testing/v3.24.

uc-pxx-board has a floor for each common package with a part of the recovery
code: a depend (tsx-base>=V) or a conflict (!tsx-kiosk<V), and
uc-pxx-boot-tools has the one of tsx-rescue-ui. When a release raises the floor
and forgets one of these packages, `apk upgrade` on a panel with that package
ends with an error and installs nothing, also no Alpine fix. The publisher sees
nothing. scripts/assemble-site.sh runs this check before a publish.

Per TREE and architecture, for the newest tsx-autoupdate, uc-pxx-board and
uc-pxx-boot-tools:
  1. Each depend NAME<op>V and conflict !NAME<op>V on a package of the project
     (tsx-*, uc-pxx-*) holds for the newest NAME in the tree.
  2. With the recovery set (uc-pxx-boot-tools 0.3.0 or newer, or a board with a
     conflict on a gated package), each of the nine gated packages has a floor
     in one of the two packages and is in the tree.
tsx-autoupdate is in rule 1 for every family: its data epoch gate needs the
tsx-base of the same release, and a promote can take one without the other.
A tree without these three packages passes. Exit 0: all hold.
Exit 1: a rule failed, or an index cannot be read. Exit 2: usage.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.dont_write_bytecode = True
from channels import newest, read_index, version_cmp  # noqa: E402

GATED = ('tsx-base', 'tsx-autoupdate', 'tsx-rescue-ui', 'tsx-kiosk', 'tsx-idled', 'tsx-ha',
         'tsx-sendspin', 'tsx-panel-app', 'tsx-sensors')
OWNERS = ('uc-pxx-board', 'uc-pxx-boot-tools')
RECOVERY = '0.3.0'
DEP_RE = re.compile(r'^(!?)([a-zA-Z0-9][a-zA-Z0-9._+-]*?)(?:(<=|>=|<|>|=|~)(.+))?$')


def holds(op, have, want):
    if op == '~':
        return have == want or have.startswith((want + '.', want + '-', want + '_'))
    c = version_cmp(have, want)
    # A version without -rN names every release of it for "=".
    if op == '=' and '-r' not in want:
        c = version_cmp(have.rsplit('-r', 1)[0], want)
    return {'<': c < 0, '<=': c <= 0, '>': c > 0, '>=': c >= 0, '=': c == 0}[op]


def check(tree):
    fails, pkgs = [], {}
    if not os.path.isdir(tree):
        return [f'no folder {tree}']
    for cat in sorted(os.listdir(tree)):
        cdir = os.path.join(tree, cat)
        for arch in sorted(os.listdir(cdir)) if os.path.isdir(cdir) else []:
            d = os.path.join(cdir, arch)
            if not os.path.isdir(d):
                continue
            path = os.path.join(d, 'APKINDEX.tar.gz')
            try:
                ent = read_index(path)
            except Exception as e:
                fails.append(f'cannot read {path}: {e}')
                continue
            if ent is None:
                if any(f.endswith('.apk') for f in os.listdir(d)):
                    fails.append(f'{d} has packages and no APKINDEX.tar.gz')
                continue
            for f in ent:
                pkgs.setdefault(arch, {}).setdefault(f['P'], {})[f['V']] = f.get('D', '').split()
    for arch, have in sorted(pkgs.items()):
        top = {n: newest(v) for n, v in have.items() if n in GATED or n in OWNERS or n.startswith(('tsx-', 'uc-pxx-'))}
        owners = [o for o in OWNERS if o in top]
        floors, conflict = {}, False
        for o in [p for p in ('tsx-autoupdate',) if p in top] + owners:
            me = f'{o}-{top[o]}'
            for dep in have[o][top[o]]:
                m = DEP_RE.match(dep)
                if not m or not m[2].startswith(('tsx-', 'uc-pxx-')):
                    continue
                neg, name, op, want = m.groups()
                if o in OWNERS and name in GATED and op in (('<', '<=') if neg else ('>', '>=')):
                    floors.setdefault(name, want)
                    conflict = conflict or bool(neg)
                if name not in top:
                    if not neg:
                        fails.append(f'{arch}: {me} depends on {dep}, and the tree has no {name}')
                    continue
                try:
                    hit = holds(op, top[name], want) if op else True
                except ValueError as e:
                    fails.append(f'{arch}: {me}: {dep}: {e}')
                    continue
                if hit == bool(neg):
                    fails.append(f'{arch}: {me} has {dep}, and the newest {name} is {top[name]}')
        if not owners:
            continue
        bt = top.get('uc-pxx-boot-tools')
        if not (conflict or bt and version_cmp(bt, RECOVERY) >= 0):
            print(f'check-common-floor: {tree}: {arch}: no recovery set ({", ".join(o + " " + top[o] for o in owners)})')
            continue
        for g in GATED:
            if g not in floors:
                fails.append(f'{arch}: neither {" nor ".join(OWNERS)} has a floor for {g}')
            if g not in top:
                fails.append(f'{arch}: the recovery set is in the tree without {g}')
        print(f'check-common-floor: {tree}: {arch}: recovery set, '
              + ', '.join(f'{g} {top.get(g, "missing")}' for g in GATED))
    return fails


def main():
    if len(sys.argv) < 2 or sys.argv[1].startswith('-'):
        print(__doc__, file=sys.stderr)
        return 2
    bad = 0
    for tree in sys.argv[1:]:
        for f in check(tree):
            print(f'check-common-floor: FAIL: {tree}: {f}', file=sys.stderr)
            bad = 1
    if not bad:
        print('check-common-floor: OK')
    return bad


if __name__ == '__main__':
    sys.exit(main())
