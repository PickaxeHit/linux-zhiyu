#!/usr/bin/env python3
"""Validate and collect matrix artifacts without transferring Kbuild objects."""
import argparse
import hashlib
import json
import os
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
from package_set import FORMATS, expected, validate
DISTROS = {d: (folder, suffix, sum(expected(d, False, True).values()))
           for d, (folder, suffix) in FORMATS.items()}


def sha(path):
    with path.open('rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def require(condition, message):
    if not condition:
        raise ValueError(message)


def collect(results, out, kernel, userspace, revision, deps_hash, stage_id):
    for distro, (folder, suffix, user_count) in DISTROS.items():
        src = results / distro
        packages = sorted((src / folder).glob('*' + suffix))
        validate(distro, packages, kernel, userspace)
        envdir = src / 'package-environments' / distro
        expected_families = {family for family, enabled in [('kernel', kernel), ('userspace', userspace)] if enabled}
        require({p.stem for p in envdir.glob('*.json')} == expected_families, f'{distro}: unexpected provenance files')
        for family in expected_families:
            data = json.loads((envdir / (family + '.json')).read_text())
            require(data['package_revision'] == revision and data['deps_sha256'] == deps_hash,
                    f'{distro}: build revision or dependency lock mismatch')
            if family == 'kernel':
                require(data['stage_id'] == stage_id, f'{distro}: stage ID mismatch')
                require(data.get('header_smoke_test') == 'passed', f'{distro}: missing header smoke-test result')
        for path in packages:
            dest = out / folder / path.name
            require(not dest.exists(), f'duplicate package: {dest}')
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, dest)
        shutil.copytree(envdir, out / 'package-environments' / distro)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--kernel', action='store_true')
    parser.add_argument('--userspace', action='store_true')
    parser.add_argument('--results', type=Path, default=Path('out/ci-results'))
    args = parser.parse_args()
    os.chdir(ROOT)
    try:
        require(args.kernel or args.userspace, 'at least one package family required')
        stage_id = Path('out/package-build.id').read_text().strip() if args.kernel else None
        collect(args.results, Path('out'), args.kernel, args.userspace, os.environ['PKG_REVISION'],
                sha(Path('deps/deps.json')), stage_id)
    except (ValueError, KeyError, OSError) as exc:
        parser.exit(1, f'{exc}\n')


if __name__ == '__main__':
    main()
