#!/usr/bin/env python3
"""Synchronize build inputs only. Published packages keep their original names."""
import argparse
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

def replace(text, pattern, value):
    text, count = re.subn(pattern, lambda m: m[1] + value + m[2], text)
    if count != 1:
        raise ValueError('版本字段缺失或重复 ' + pattern)
    return text

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    version, number = (ROOT / 'VERSION').read_text().split()
    if not re.fullmatch(r'\d+\.\d+(?:\.\d+)?', version) or not re.fullmatch('[1-9][0-9]*', number):
        parser.error('VERSION 应为版本号和整数构建号')
    apple = [(r'(<key>CFBundleShortVersionString</key>\s*<string>)[^<]+(</string>)', version),
             (r'(<key>CFBundleVersion</key>\s*<string>)[^<]+(</string>)', number)]
    targets = {
        'Apple/TouchMac-Local-Info.plist': apple,
        'Apple/TouchPhone-Info.plist': apple,
        'Mobile/android/AndroidManifest.xml': [(r'(android:versionName=")[^"]+(")', version),
                                               (r'(android:versionCode=")\d+(")', number)],
        'Mobile/harmony/AppScope/app.json5': [(r'("versionName":\s*")[^"]+(")', version),
                                               (r'("versionCode":\s*)\d+(\s*[,}])', number)]
    }
    changes = {}
    for name, fields in targets.items():
        path = ROOT / name
        original = output = path.read_text()
        for pattern, value in fields:
            output = replace(output, pattern, value)
        if output != original:
            changes[path] = output
    if args.check and changes:
        raise SystemExit('版本不一致，运行 python3 Scripts/version.py 同步 ' + ', '.join(p.name for p in changes))
    for path, output in changes.items():
        path.write_text(output)
    print(f'iOS / macOS / Android / HarmonyOS   {version} ({number})')

if __name__ == '__main__':
    main()
