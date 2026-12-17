#!/usr/bin/env python3
"""Verify that the app carries its compiled SwiftPM resources without fallback.

SwiftPM's generated Bundle.module accessor can fall back to an absolute build
path. A local launch therefore cannot prove that a distributed app is complete.
Compare the copied resources with the build products instead.
"""
import argparse
import hashlib
from pathlib import Path

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--bin-dir', type=Path, required=True)
parser.add_argument('--app', type=Path, required=True)
args = parser.parse_args()
bundles = sorted(args.bin_dir.glob('*.bundle'))
if not any(bundle.name == 'LaTeX-LanguageKit_LaTeXRendering.bundle' for bundle in bundles):
    raise SystemExit('Compiled LaTeX rendering resource bundle not found')
errors = []
math = args.app / 'Contents/Resources/LaTeX-LanguageKit_LaTeXRendering.bundle/KaTeX'
for name in ('katex-0.19.1.min.js', 'LICENSE'):
    if not (math / name).is_file():
        errors.append(f'Missing packaged LaTeX rendering resource: {name}')
count = 0
for bundle in bundles:
    for source in bundle.rglob('*'):
        if not source.is_file():
            continue
        relative = source.relative_to(args.bin_dir)
        target = args.app / 'Contents/Resources' / relative
        if not target.is_file():
            errors.append(f'Missing packaged resource: {relative}')
        elif hashlib.sha256(source.read_bytes()).digest() != hashlib.sha256(target.read_bytes()).digest():
            errors.append(f'Packaged resource differs: {relative}')
        count += 1
if errors:
    raise SystemExit('\n'.join(errors))
print(f'App resources verified: {len(bundles)} bundles, {count} files.')
