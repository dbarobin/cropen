#!/usr/bin/env bash
# Fails when the code uses red or a color close to it. Cropen marks problems in amber.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 - <<'PY'
import colorsys, glob, re, sys
bad = []
for path in glob.glob('App/**/*.swift', recursive=True) + glob.glob('Packages/*/Sources/**/*.swift', recursive=True) + glob.glob('assets/logo/*.svg') + glob.glob('App/Resources/**/*.svg', recursive=True):
    for number, line in enumerate(open(path, encoding='utf-8'), 1):
        if re.search(r'\.(systemRed|red|systemPink|pink)\b(?!\s*[,)*:]?\s*(green|=))', line) and 'color.red' not in line or 'role: .destructive' in line:
            bad.append((path, number, line.strip()))
        for value in re.findall(r'(?:0x|#)([0-9A-Fa-f]{6})\b', line):
            r, g, b = (int(value[i:i + 2], 16) / 255 for i in (0, 2, 4))
            hue, _, saturation = colorsys.rgb_to_hls(r, g, b)
            if saturation > 0.15 and max(r, g, b) - min(r, g, b) > 0.08 and not 34 <= hue * 360 <= 330:
                bad.append((path, number, '#' + value))
for item in bad: print('%s:%d: %s' % item)
sys.exit(1 if bad else 0)
PY
echo "No red found"
