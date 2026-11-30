#!/usr/bin/env python3
"""Verify package families against the source distribution policy."""
import argparse
from collections import Counter
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FORMATS = {'debian': ('pkgs', '.deb'), 'arch': ('pkgs', '.pkg.tar.zst'),
           'fedora': ('rpms/aarch64', '.rpm'), 'void': ('xbps', '.xbps')}
POLICY = ROOT / 'deps/package-sources.json'
KERNEL = {f'linux-zhiyu-{name}': 1 for name in ('modules','headers','firmware','images')}

def expected(distro, kernel, userspace, policy=POLICY):
    names = dict(KERNEL) if kernel else {}
    if userspace:
        names.update(json.loads(Path(policy).read_text())[distro]['published'])
    return names

def validate(distro, packages, kernel, userspace, policy=POLICY):
    names = expected(distro, kernel, userspace, policy)
    counts = Counter()
    sep = '_' if distro == 'debian' else '-'
    for p in packages:
        # Match longest package name to disambiguate names sharing a prefix.
        name = next((n for n in sorted(names, key=len, reverse=True)
                     if p.name.startswith(n+sep)), None)
        if not name:
            raise ValueError(f'{distro}: unexpected package {p.name}')
        counts[name] += 1
    if dict(counts) != names:
        raise ValueError(f'{distro}: expected {names}, got {dict(counts)}')

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('distro', choices=FORMATS)
    parser.add_argument('directory', type=Path)
    parser.add_argument('--kernel', action='store_true')
    parser.add_argument('--userspace', action='store_true')
    parser.add_argument('--policy', type=Path, default=POLICY)
    args = parser.parse_args()
    try:
        validate(args.distro, sorted(args.directory.glob('*'+FORMATS[args.distro][1])),
                 args.kernel, args.userspace, args.policy)
    except (OSError, ValueError, KeyError) as exc:
        parser.exit(1, str(exc)+'\n')
