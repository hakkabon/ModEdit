#!/usr/bin/env python3
"""Keep UI frameworks and source-file sharing out of the portable core."""
from pathlib import Path
import re

root = Path(__file__).resolve().parent.parent
errors = []
for file in (root / 'Sources/ModEditCore').rglob('*.swift'):
    if re.search(r'^\s*(?:@\w+\s+)?import\s+(ModEditAppKit|AppKit|UIKit|SwiftUI|WebKit|PDFKit|DOTRendering|SwiftLayoutRendering)\b', file.read_text(), re.M):
        errors.append(f'{file.relative_to(root)} imports a UI framework')
project = (root / 'iPad/ModEdit-iPad.xcodeproj/project.pbxproj').read_text()
if '../Sources/ModEditCore/' in project:
    errors.append('iPad still compiles individual core source files')
if 'productName = ModEditCore;' not in project:
    errors.append('iPad does not consume the ModEditCore package product')
if errors:
    raise SystemExit('\n'.join(errors))
print('Core boundary verified: no UI imports; iPad links the shared package product.')
