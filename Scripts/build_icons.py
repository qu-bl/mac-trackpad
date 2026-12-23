"""Generate neutral code brackets for self-builds. No reads of artwork or network."""
import json
import struct
import zlib

def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))

def placeholder(kind):
    # Solid background, transparent foreground or a flat RGB launcher icon.
    alpha = kind == 'foreground'
    paper = bytes((0, 0, 0, 0)) if alpha else bytes((34, 38, 47))
    ink = bytes((246, 248, 251, 255)) if alpha else bytes((246, 248, 251))
    pixels = bytearray()
    for y in range(1024):
        pixels.append(0)
        d = abs(511.5 - y)
        if d > 160 or kind == 'background':
            pixels.extend(paper * 1024)
            continue
        a = round(298 + d * 0.82)
        edge = paper * a + ink * 61 + paper * (451 - a)
        pixels.extend(edge + paper * (451 - a) + ink * 61 + paper * a)
    header = struct.pack('>IIBBBBB', 1024, 1024, 8, 6 if alpha else 2, 0, 0, 0)
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + chunk(b'IDAT', zlib.compress(pixels, 9)) + chunk(b'IEND', b'')

def ensure_icons(root):
    mobile = root / 'Mobile'
    media = mobile / 'harmony/AppScope/resources/base/media'
    layers = [media / 'trackpad_base.png', media / 'trackpad_hand.png']
    if layers[0].exists() != layers[1].exists():
        raise SystemExit('Incomplete launcher artwork. Supply both HarmonyOS layers or remove both for placeholders.')
    for path, kind in zip(layers + [mobile / 'shared/icon.png'], ['background', 'foreground', 'flat']):
        if not path.exists():
            path.write_bytes(placeholder(kind))
    for name in ('MacAppIcon', 'MacTestTrackpad'):
        folder = root / 'Apple/Artwork' / (name + '.icon')
        if folder.exists():
            continue
        (folder / 'Assets').mkdir(parents=True)
        (folder / 'Assets/Code.svg').write_text(
            '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
            '<path d="M451 358L320 512l131 154M573 358l131 154-131 154" fill="none" stroke="#F6F8FB" stroke-width="60" stroke-linejoin="round"/></svg>')
        icon = {'fill': {'linear-gradient': ['srgb:0.20,0.22,0.26,1.0', 'srgb:0.10,0.12,0.16,1.0']},
                'groups': [{'layers': [{'image-name': 'Code.svg', 'name': 'Code'}], 'name': 'Self Build',
                            'shadow': {'kind':'neutral', 'opacity':0.0}, 'specular':False,
                            'translucency': {'enabled':False, 'value':0.0}}],
                'supported-platforms': {'circles': ['watchOS'], 'squares': 'shared'}}
        (folder / 'icon.json').write_text(json.dumps(icon, indent=2)+'\n')
