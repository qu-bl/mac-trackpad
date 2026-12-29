"""Small Rive 7.4 artboard writer shared by the shell and phone replay generators.
Objects and properties follow the generated rive-runtime headers.
"""
from math import atan2, hypot
import struct

from fontTools.pens.basePen import BasePen

out = bytearray(b'RIVE\x07\x04\x00\x00')
index = -1


def uint(n):
    while n >= 128:
        out.append((n & 127) | 128)
        n >>= 7
    out.append(n)


def obj(kind, props):
    global index
    uint(kind)
    for key, value in props.items():
        uint(key)
        if key in (4, 55):
            data = value.encode()
            uint(len(data))
            out.extend(data)
        elif key in (5, 32, 40, 51, 53, 56, 57, 59, 67, 68, 196):
            uint(value)
        elif key in (37, 38):
            out.extend(struct.pack('<I', int(value, 16)))
        else:
            out.extend(struct.pack('<f', value))
    uint(0)
    index += 1
    return index


def board(name, w, h):
    global index
    index = -1
    obj(1, {4: name, 7: w, 8: h, 196: 0})


def shape(x=0, y=0):
    return obj(3, {13: x, 14: y})


def fill(s, paint):
    f = obj(20, {5: s})
    if isinstance(paint, str):
        obj(18, {5: f, 37: paint})
    else:
        kind, x1, y1, x2, y2, *colors = paint
        g = obj(kind, {5: f, 42: x1, 33: y1, 34: x2, 35: y2})
        for t, color in colors:
            obj(19, {5: g, 38: color, 39: t})


def rect(x, y, w, h, color, radius=0):
    s = shape(x+w/2, y+h/2)
    obj(7, {5: s, 20: w, 21: h, 31: radius})
    fill(s, color)


def ellipse(x, y, w, h, paint):
    s = shape(x, y)
    obj(4, {5: s, 20: w, 21: h})
    fill(s, paint)


def poly(s, points):
    path = obj(16, {5: s, 32: 1})
    for x, y, *handles in points:
        prop = {5: path, 24: x, 25: y}
        if handles:
            for k, (dx, dy) in zip([84, 86], handles):
                prop[k], prop[k+1] = atan2(dy, dx), hypot(dx, dy)
        obj(6 if handles else 5, prop)


class Outline(BasePen):
    def __init__(self, s, x, y, scale, glyphs):
        super().__init__(glyphs)
        self.s, self.x, self.y, self.scale = s, x, y, scale

    def point(self, p):
        return (self.x+p[0]*self.scale, self.y-p[1]*self.scale, (0, 0), (0, 0))

    def _moveTo(self, p):
        self.vertices = [self.point(p)]

    def _lineTo(self, p):
        self.vertices.append(self.point(p))

    def _curveToOne(self, a, b, c):
        x, y, incoming, _ = self.vertices[-1]
        self.vertices[-1] = (x, y, incoming, (self.point(a)[0]-x, self.point(a)[1]-y))
        x, y = self.point(c)[:2]
        self.vertices.append((x, y, (self.point(b)[0]-x, self.point(b)[1]-y), (0, 0)))

    def _closePath(self):
        v = self.vertices
        if v[-1][:2] == v[0][:2]:
            v[0] = (*v[0][:2], v[-1][2], v[0][3])
            v.pop()
        poly(self.s, v)
