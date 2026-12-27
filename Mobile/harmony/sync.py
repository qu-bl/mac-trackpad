#!/usr/bin/env python3
"""Stage the shared local page and launcher artwork."""
from pathlib import Path
import argparse, shutil, re, json, tempfile, filecmp, sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from support import prepare

ROOT = Path(__file__).resolve().parent
SOURCE = ROOT.parent / 'shared'
TARGET = ROOT / 'entry/src/main/resources/rawfile/pad'
SPLASH = ROOT / 'entry/src/main/resources/base/media/launch_icon.png'
MEDIA = ROOT / 'AppScope/resources/base/media'

def check_launcher():
    app = json.loads((ROOT / 'AppScope/app.json5').read_text())['app']
    module = json.loads((ROOT / 'entry/src/main/module.json5').read_text())['module']
    entry = next(a for a in module['abilities'] if a['name'] == module['mainElement'])
    if app.get('icon') != '$media:layered_image' or entry.get('icon') != app['icon']:
        raise SystemExit("应用和主入口必须使用同一个分层图标")
    layers = json.loads((MEDIA / 'layered_image.json').read_text())['layered-image']
    for kind, color_type in [('background', 2), ('foreground', 6)]:
        ref = layers.get(kind, '')
        if not re.fullmatch(r'\$media:[a-z0-9_]+', ref):
            raise SystemExit(f"图标缺少图层 {kind}")
        path = MEDIA / (ref.split(':')[1] + '.png')
        with path.open('rb') as stream:
            head = stream.read(26)
        if (head[:8] != b'\x89PNG\r\n\x1a\n' or head[12:16] != b'IHDR'
                or head[16:24] != (1024).to_bytes(4, 'big') * 2 or head[25] != color_type):
            raise SystemExit(f"{path.name} 应为 1024 × 1024 的 PNG，背景用 RGB，前景用 RGBA")

def check():
    if not SOURCE.is_dir():
        raise SystemExit("缺少同级 shared 目录")
    check_launcher()
    files = {}
    for src in SOURCE.rglob('*'):
        rel = src.relative_to(SOURCE)
        if src.is_symlink():
            raise SystemExit(f"不接受链接文件 {rel}")
        if src.is_dir() or any(part.startswith('.') for part in rel.parts):
            continue
        if rel.parts[0] in ("lessons", "fallback"): continue
        if not src.is_file() or src.suffix.lower() not in (
                '.html','.css','.js','.png','.txt'):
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
    if not SPLASH.exists() or not filecmp.cmp(files['icon.png'], SPLASH, shallow=False):
        raise SystemExit("启动图标不一致")

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    files = check()
    with tempfile.TemporaryDirectory(prefix='pad-sync-', dir=ROOT) as tmp:
        temp = Path(tmp) / 'pad'
        for name, src in files.items():
            out = temp / name
            out.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(src, out)
        prepare(temp)
        # Keep comparisons independent of the installed files, even on first sync.
        expected = {name: temp / name for name in files}
        if not args.check:
            for dest in (TARGET, SPLASH):
                if dest.is_symlink() or dest.resolve() != dest:
                    raise SystemExit("资源目录不能为链接")
                dest.parent.mkdir(parents=True, exist_ok=True)
            installed = []
            try:
                web = Path(tmp) / 'web'
                shutil.copytree(temp, web)
                splash = Path(tmp) / 'launch_icon.png'
                shutil.copyfile(files['icon.png'], splash)
                for dest, staged in ((TARGET, web), (SPLASH, splash)):
                    backup = Path(tmp) / ('previous-' + dest.name)
                    if dest.exists():
                        dest.rename(backup)
                    installed.append((dest, backup, staged))
                    staged.rename(dest)
                verify(expected)
            except Exception:
                for dest, backup, staged in reversed(installed):
                    if dest.exists():
                        dest.rename(staged)
                    if backup.exists():
                        backup.rename(dest)
                raise
        else:
            verify(expected)
    print(f'已核对 {len(files)} 个本地资源。')

if __name__ == '__main__':
    main()
