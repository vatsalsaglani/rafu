"""The colours of the yarn that evolved: a gradient of three colours of a theme.

RafuMascotDye in Sources/RafuApp/Notch/NotchMascotEvolution.swift does the same
in the app. Keep the two in step: `python dye.py` prints the numbers that
NotchMascotEvolutionTests has for each theme.

Colours are sRGB, 0 to 1. The gradient is mixed in OKLab, so that it has no grey
part between two colours.
"""
import json
import math
import os
import sys

import numpy as np

EVOLUTIONS = ("dipDyed", "spaceDyed", "threeYarns")     # the order of the channels in dye.png
STEPS = 32
TO_LMS = np.array([[.4122214708, .5363325363, .0514459929], [.2119034982, .6806995451, .1073969566],
                   [.0883024619, .2817188376, .6299787005]])
TO_LAB = np.array([[.2104542553, .7936177850, -.0040720468], [1.9779984951, -2.4285922050, .4505937099],
                   [.0259040371, .7827717662, -.8086757660]])


def to_linear(color):
    return np.where(color <= .04045, color / 12.92, ((color + .055) / 1.055) ** 2.4)


def from_linear(linear):
    return np.where(linear <= .0031308, linear * 12.92, 1.055 * np.clip(linear, 0, None) ** (1 / 2.4) - .055)


def lab(color):
    return TO_LAB @ np.cbrt(TO_LMS @ to_linear(np.asarray(color, float)))


def from_lab(value):
    return from_linear(np.clip(np.linalg.inv(TO_LMS) @ (np.linalg.inv(TO_LAB) @ value) ** 3, 0, 1))


def polar(color):
    """Lightness, strength, and hue in degrees."""
    light, a, b = lab(color)
    return light, math.hypot(a, b), math.degrees(math.atan2(b, a)) % 360


def from_polar(light, strength, hue):
    return from_lab(np.array([light, strength * math.cos(math.radians(hue)), strength * math.sin(math.radians(hue))]))


def stops(accent, others):
    """The accent and two more colours, which go one way round the colour wheel:
    the second about 55 degrees from the accent, the third about 115. Colours of
    the theme come first. The accent turned on the wheel fills in for a theme that
    has none there, and keeps the gradient away from a green in the middle."""
    light, strength, hue = polar(accent)
    if strength < .02:
        hue = 290                               # a grey accent has no hue
    kept = [c for c in others if polar(c)[1] > .07]

    def green(color):
        return 95 < polar(color)[2] < 175

    best = None
    for way in (1, -1):
        pool = [(c, 0) for c in kept] + [
            (from_polar(max(light, .68), max(strength, .11), hue + way * turn), 25) for turn in (60, 115)]
        pool = [(((polar(c)[2] - hue + 180) % 360 - 180) * way, c, cost) for c, cost in pool]
        for near, second, cost in pool:
            for far, third, more in pool:
                if 25 <= near <= 110 and near + 25 <= far <= 175:
                    total = abs(near - 55) + abs(far - 115) + cost + more
                    if not 95 < hue < 175:
                        total += 150 * (green(second) + green(third))
                    if best is None or total < best[0]:
                        best = (total, second, third)
    out = [np.asarray(accent, float)]
    for color in best[1:]:
        # As light as the accent or a little lighter, and almost as strong.
        l, s, h = polar(color)
        out.append(from_polar(min(max(l, light - .04), light + .10), max(s, .8 * strength), h))
    return out


def gradient(colors, white=0.0):
    """STEPS + 1 colours from the first to the third. `white` is mixed in."""
    points = [lab(c) for c in colors]
    out = []
    for i in range(STEPS + 1):
        at = 2 * i / STEPS
        k = min(int(at), 1)
        part = at - k
        value = points[k] + (points[k + 1] - points[k]) * part
        # Half-way between two hues a mix is weaker. Keep it strong.
        ends = [math.hypot(*p[1:]) for p in points[k:k + 2]]
        want, now = .86 * (ends[0] + (ends[1] - ends[0]) * part), math.hypot(*value[1:])
        if .02 < now < want:
            value = value * np.array([1, want / now, want / now])
        out.append(from_lab(value + (np.array([1, 0, 0]) - value) * white))
    return np.array(out)


def theme_others(theme):
    """The colours of the code in a theme, in the order of their names."""
    syntax = theme["syntax"]
    found = [syntax[k] if isinstance(syntax[k], str) else (syntax[k] or {}).get("color") for k in sorted(syntax)]
    return [np.array([int(c.lstrip("#")[i:i + 2], 16) for i in (0, 2, 4)]) / 255 for c in found if c]


if __name__ == "__main__":
    folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../Resources/Themes")
    for name in sorted(os.listdir(folder)):
        theme = json.load(open(f"{folder}/{name}"))
        if "syntax" not in theme:
            continue
        text = theme["ui"]["accent"].lstrip("#")
        accent = np.array([int(text[i:i + 2], 16) for i in (0, 2, 4)]) / 255
        print(name[:-5], *("#%02X%02X%02X" % tuple(np.round(c * 255).astype(int)) for c in stops(accent, theme_others(theme))))
