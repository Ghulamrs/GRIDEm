#!/usr/bin/env python3
# =============================================================================
#  toolchain-diff.py - GRIDEm's Resources/toolchain.json against GRIDEd's.
#  The two must say the same thing except which target is the host:
#  targets.*.host and targets.*.run, and the header comment - and what only
#  the host links, which GRIDEd's file never needs: the host target's linker
#  role, and a tool or library of GRIDEm's own that serves the host alone. Exit 0 when they
#  agree, 1 (with the differences) when they do not.
#    python3 Tools/toolchain-diff.py [path/to/GRIDE1/common/toolchain.json]
# =============================================================================
import json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
MINE = os.path.join(HERE, '..', 'Resources', 'toolchain.json')
INSIDE = os.path.join(HERE, '..', '..', 'common', 'toolchain.json')   # GRIDEm inside GRIDE1: GRIDEd's file since it moved to common/
THEIRS = sys.argv[1] if len(sys.argv) > 1 else (INSIDE if os.path.exists(INSIDE) else
         os.path.join(HERE, '..', '..', 'GRIDE1', 'common', 'toolchain.json'))

def read(path):
    with open(path, encoding='utf-8') as f:
        return json.loads(re.sub(r'^\s*//.*$', '', f.read(), flags=re.M))

def load(path, hosts=(), other=None):
    doc = read(path)
    for arch, t in doc.get('targets', {}).items():
        if isinstance(t, dict):
            t.pop('host', None)
            t.pop('run', None)
            if arch in hosts: t.get('roles', {}).pop('linker', None)
    if other is not None:
        # GRIDEm's own: a tool or a library for the host alone that GRIDEd's file has no entry for
        for k in [k for k, v in doc.get('tools', {}).items() if k not in other.get('tools', {}) and set(v.get('targets', [])) <= set(hosts)]:
            del doc['tools'][k]
        for k in [k for k, v in doc.get('libraries', {}).items() if k not in other.get('libraries', {}) and v.get('target') in hosts]:
            del doc['libraries'][k]
    return doc

def walk(a, b, where, out):
    if type(a) != type(b):
        out.append('%s: %r vs %r' % (where, a, b)); return
    if isinstance(a, dict):
        for k in sorted(set(a) | set(b)):
            if k not in a: out.append('%s.%s: only in GRIDEd' % (where, k))
            elif k not in b: out.append('%s.%s: only in GRIDEm' % (where, k))
            else: walk(a[k], b[k], where + '.' + k, out)
    elif a != b:
        out.append('%s: %r vs %r' % (where, a, b))

diffs = []
HOSTS = tuple(a for a, t in read(MINE).get('targets', {}).items() if isinstance(t, dict) and t.get('host'))
walk(load(MINE, HOSTS, read(THEIRS)), load(THEIRS, HOSTS), 'toolchain', diffs)
if diffs:
    print('GRIDEm and GRIDEd toolchain.json differ beyond the host fields:')
    for d in diffs: print('  ' + d)
    sys.exit(1)
print('toolchain.json: GRIDEm and GRIDEd agree (apart from the host)')
