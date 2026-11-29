#!/usr/bin/env python3
"""Check literal Swift UI strings against the app's String Catalog."""
import json
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parent.parent
catalog = json.loads((root / 'Sources/PillboxApp/Resources/Localizable.xcstrings').read_text())['strings']
start = re.compile(r'(?:\bText\s*\(|\bString\s*\(\s*localized\s*:|\b(?:Button|Toggle|Picker|SecureField)\s*\(|\b(?:messageText|informativeText|title)\s*=\s*|\baddButton\s*\(\s*withTitle\s*:)\s*"')
errors = []
for path in sorted((root / 'Sources/PillboxApp').rglob('*.swift')):
    source = path.read_text()
    for match in start.finditer(source):
        i = match.end()
        key = ''
        while i < len(source) and source[i] != '"':
            if source.startswith('\\(', i):
                depth, j = 1, i + 2
                while j < len(source) and depth:
                    if source[j] == '(': depth += 1
                    if source[j] == ')': depth -= 1
                    j += 1
                expression = source[i + 2:j - 1]
                numeric = re.search(r'\b(count|more|active|seconds|limit)\b', expression)
                key += '%lld' if numeric else '%@'
                i = j
            elif source[i] == '\\' and i + 1 < len(source):
                key += {'n': '\n', 't': '\t', '"': '"', '\\': '\\'}.get(source[i + 1], source[i + 1])
                i += 2
            else:
                key += source[i]
                i += 1
        if key not in catalog:
            errors.append(f'{path.relative_to(root)}:{source.count(chr(10), 0, match.start()) + 1}: missing catalog key {key!r}')
if errors:
    print('\n'.join(errors), file=sys.stderr)
    sys.exit(1)
print('Localization literals are present in the catalog.')
