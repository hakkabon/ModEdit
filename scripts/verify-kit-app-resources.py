#!/usr/bin/env python3
"""Run grammar providers in a signed app with their build fallback unavailable.

Normally this uses ModEdit's exact public revisions. --staged-root is only for
validating unpublished resource fixes, and never edits ModEdit's dependencies.
"""
import argparse
import json
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--staged-root', type=Path)
args = parser.parse_args()
repo = Path(__file__).resolve().parent.parent
pins = {p['identity']: p for p in json.loads((repo / 'Package.resolved').read_text())['pins']}
kits = [('PL0-LanguageKit', 'PL0Language'), ('BibTeX-LanguageKit', 'BibTeXLanguage'),
        ('YAML-LanguageKit', 'YAMLMetadata'), ('AsciiDoc-LanguageKit', 'AsciiDocLanguage'),
        ('Org-LanguageKit', 'OrgLanguage')]

def requirement(name, staged=False):
    if staged and args.staged_root:
        path = (args.staged_root / name).resolve()
        if not (path / 'Package.swift').is_file():
            raise SystemExit(f'Missing staged package: {path}')
        return '.package(path: ' + json.dumps(str(path)) + ')'
    pin = pins[name.lower()]
    return '.package(url: ' + json.dumps(pin['location']) + ', revision: ' + json.dumps(pin['state']['revision']) + ')'

def run(command, cwd):
    subprocess.run(command, cwd=cwd, check=True)

with tempfile.TemporaryDirectory(prefix='modedit-kit-app-') as temporary:
    work = Path(temporary)
    sources = work / 'Sources/KitResourceSmoke'
    sources.mkdir(parents=True)
    shutil.copy2(repo / 'Validation/KitResourceSmoke/Smoke.swift', sources)
    dependencies = [requirement(name, True) for name, _ in kits]
    dependencies += [requirement('Language-Tooling'), requirement('Incremental-Parsing')]
    products = [f'.product(name: "{module}", package: "{name}")' for name, module in kits]
    products += ['.product(name: "LanguageTooling", package: "Language-Tooling")',
                 '.product(name: "IncrementalParsing", package: "Incremental-Parsing")']
    manifest = ('// swift-tools-version: 6.1\nimport PackageDescription\n'
                'let package = Package(name: "KitResourceSmoke", platforms: [.macOS(.v13)], dependencies: [\n'
                + ',\n'.join(dependencies) + '\n], targets: [.executableTarget(name: "KitResourceSmoke", dependencies: [\n'
                + ',\n'.join(products) + '\n])])\n')
    (work / 'Package.swift').write_text(manifest)
    run(['swift', 'build', '--jobs', '2'], work)
    binary = Path(subprocess.check_output(['swift', 'build', '--show-bin-path'], cwd=work, text=True).strip())
    app = work / 'KitResourceSmoke.app'
    executable = app / 'Contents/MacOS/KitResourceSmoke'
    resources = app / 'Contents/Resources'
    executable.parent.mkdir(parents=True)
    resources.mkdir()
    shutil.copy2(binary / 'KitResourceSmoke', executable)
    for bundle in binary.glob('*.bundle'):
        shutil.copytree(bundle, resources / bundle.name)
    with (app / 'Contents/Info.plist').open('wb') as output:
        plistlib.dump(dict(CFBundleExecutable='KitResourceSmoke', CFBundleIdentifier='org.modedit.resource-smoke',
                          CFBundlePackageType='APPL', CFBundleVersion='1'), output)
    run(['codesign', '--force', '--sign', '-', str(app)], work)
    run(['codesign', '--verify', '--deep', '--strict', str(app)], work)
    # All generated Bundle.module build paths now point to missing directories.
    # Only the resources inside the signed app may satisfy grammar loading.
    (work / '.build').rename(work / 'hidden-build')
    run([str(executable)], work)
    print('Installed-app grammar resource workflow passed.')
