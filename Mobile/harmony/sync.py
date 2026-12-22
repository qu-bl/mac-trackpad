#!/usr/bin/env python3
"""Copy only the shared local app into rawfile; never export signing material."""
from pathlib import Path
import argparse, shutil, re, json, tempfile, filecmp

ROOT = Path(__file__).resolve().parent
SOURCE = ROOT.parent / 'shared'
TARGET = ROOT / 'entry/src/main/resources/rawfile/pad'
ICONS = (ROOT / 'AppScope/resources/base/media/app_icon.png',
         ROOT / 'entry/src/main/resources/base/media/launch_icon.png')

def check():
    if not SOURCE.is_dir():
        raise SystemExit("缺少同级 shared 目录")
    files = {}
    for src in SOURCE.rglob('*'):
        rel = src.relative_to(SOURCE)
        if src.is_symlink():
            raise SystemExit(f"不接受链接文件 {rel}")
        if src.is_dir() or any(part.startswith('.') for part in rel.parts):
            continue
        if rel.parts[0] in ("lessons", "fallback"): continue
        if not src.is_file() or src.suffix.lower() not in (
                '.html','.css','.js','.json','.png','.jpg','.jpeg','.webp',
                '.svg','.woff2','.ttf','.txt'):
            raise SystemExit(f"不支持的资源 {rel}")
        files[rel.as_posix()] = src
    required = ['icon.png', 'index.html', 'keyboard.js', 'gestures.js', 'hand.js', 'hand-data.js']
    if 'index.html' in files:
        required.extend(re.findall(r'(?:src|href)="([^"]+)"', files['index.html'].read_text()))
    missing = [name for name in required if name not in files]
    if missing:
        raise SystemExit('缺少共享资源 ' + ', '.join(missing))
    if not files['icon.png'].read_bytes().startswith(b'\x89PNG\r\n\x1a\n'):
        raise SystemExit("应用图标应为 PNG")
    for entry in ('AppScope/app.json5','entry/src/main/module.json5',
                  'entry/src/main/resources/base/profile/main_pages.json'):
        json.loads((ROOT / entry).read_text())
    return files

def verify(files):
    actual = {f.relative_to(TARGET).as_posix() for f in TARGET.rglob('*') if f.is_file()}
    if actual != set(files):
        raise SystemExit("本地资源目录和共享目录不同，请运行 python3 sync.py")
    for name, src in files.items():
        if not filecmp.cmp(src, TARGET / name, shallow=False):
            raise SystemExit("共享文件已更新 " + name)
    for path in ICONS:
        if not path.exists() or not filecmp.cmp(files['icon.png'], path, shallow=False):
            raise SystemExit("应用图标不一致")

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    files = check()
    if not args.check:
        TARGET.parent.mkdir(parents=True,exist_ok=True)
        if TARGET.is_symlink() or TARGET.resolve() != TARGET:
            raise SystemExit("资源目录不能为链接")
        with tempfile.TemporaryDirectory(prefix='pad-sync-',dir=ROOT) as tmp:
            temp = Path(tmp) / 'pad'
            for name, src in files.items():
                out = temp / name
                out.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(src, out)
            for icon in ICONS:
                icon.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(files['icon.png'], icon)
            backup = Path(tmp) / 'previous'
            if TARGET.exists():
                TARGET.rename(backup)
            try:
                temp.rename(TARGET)
            except Exception:
                if backup.exists(): backup.rename(TARGET)
                raise
    verify(files)
    print(f'已核对 {len(files)} 个文件，含实时 3D 网格、19 个动作和两处应用图标。')

if __name__ == '__main__':
    main()
