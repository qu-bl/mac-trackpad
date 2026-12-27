"""Prepare the optional recommendation in the staging directory."""
import os
from pathlib import Path
import sys

def prepare(target):
    if target.name not in ('assets', 'pad') or target.is_symlink():
        raise ValueError('需要独立的构建资源目录')
    if os.environ.get('PAD_SELF_BUILT') == '1':
        script = target / 'support.js'
        text = script.read_text()
        if text.count('available:()=>true') != 1:
            raise ValueError('无法设置自建版本')
        script.write_text(text.replace('available:()=>true','available:()=>false'))
    for path in [target/'index.html', *target.glob('*.css'), *target.glob('*.js')]:
        text = path.read_text()
        if any(term in text for term in ('买断','恢复购买','立即购买','付费','收费','purchase','freshPurchase','storeBusy')):
            raise ValueError('免费版仍有购买入口 ' + path.name)

if __name__ == '__main__':
    prepare(Path(sys.argv[1]).resolve())
