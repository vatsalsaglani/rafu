"""Every move of the mascot, as numbers. One table for Blender and for the app.

    python moves.py moves.json

`table(name)` gives each channel sampled FPS times a second. Lengths are design
points, angles are degrees, clockwise as seen from the front. At rest a channel
has the value in REST. A channel that never changes is left out of the file.

  x, lift      travel to the right, and height above the ground
  sx, sz       squash and stretch, times the settled shape
  lean         tilt of the whole mascot round the point where it stands
  roll         turn of the ball round its centre
  turn         turn of the body toward its right side
  lx ly rx ry  steps of the left and the right foot
  feet         size of the feet; 0 when they are tucked into the yarn
  ant, reel    tilt of the antenna, and its length; 0 when it is wound in
  blink        height of the eyes
  gx, gy       glance
  spin bead star  the thread trail, the loop bead and the sparkles
  tail         length of the loose yarn on the ground, from its end to the ball
"""
import json
import math
import sys

FPS = 30
TURN = 2 * math.pi * 160            # travel of one full turn of the ball
REST = dict(x=0, lift=0, sx=1, sz=1, lean=0, roll=0, turn=0, lx=0, ly=0, rx=0, ry=0, feet=1,
            ant=0, reel=1, blink=1, gx=0, gy=0, spin=0, bead=1, star=1, tail=0)
# How far the ball drops when the feet are tucked in, and it lies on the ground.
TUCK = -19


def smooth(t):
    t = min(max(t, 0), 1)
    return t * t * (3 - 2 * t)


def keys(t, *points):
    """Smooth steps between (time, value) points."""
    if t <= points[0][0]:
        return points[0][1]
    for (a, x), (b, y) in zip(points, points[1:]):
        if t <= b:
            return x + (y - x) * smooth((t - a) / (b - a))
    return points[-1][1]


def ring(t, start, size, period=0.34, fade=0.28):
    """A spring that rings down after `start`."""
    t -= start
    return 0 if t < 0 else size * math.sin(2 * math.pi * t / period) * math.exp(-t / fade)


def wink(t, *times):
    return min([1.0] + [0.1 + 0.9 * min(abs(t - c) / 0.13, 1) for c in times])


def round_out(sz):
    """The width that keeps the amount of yarn the same."""
    return 1 / math.sqrt(sz)


def idle(t):
    breath = (1 - math.cos(2 * math.pi * t / 5)) / 2
    return dict(sx=1 + .015 * breath, sz=1 - .015 * breath, ant=5 * math.sin(2 * math.pi * t / 5),
                blink=wink(t, 2.4, 7.4),
                gx=keys(t, (3.4, 0), (3.8, 9), (5.0, 9), (5.4, 0), (8.0, 0), (8.4, -8), (9.4, -8), (9.8, 0)),
                gy=keys(t, (3.4, 0), (3.8, -2), (5.0, -2), (5.4, 0), (8.0, 0), (8.4, 1), (9.4, 1), (9.8, 0)))


STRIDE = 92.0                       # travel of two steps
WALK = 150.0                        # how far it walks to each side


def walk(t):
    """To the right, back past the middle to the left, and home. Feet do not slip."""
    legs = [(0.0, 0, 0), (0.35, 0, 0), (1.95, WALK, WALK), (2.45, WALK, WALK),
            (5.45, -WALK, 3 * WALK), (5.95, -WALK, 3 * WALK), (7.55, 0, 4 * WALK), (8.4, 0, 4 * WALK)]
    x = gone = 0
    for (a, x0, d0), (b, x1, d1) in zip(legs, legs[1:]):
        if a <= t <= b:
            u = (t - a) / (b - a)
            u = u + (smooth(u) - u) * .35          # ease in and out a little
            x, gone = x0 + (x1 - x0) * u, d0 + (d1 - d0) * u
    way = keys(t, (0.05, 0), (0.4, 1), (1.95, 1), (2.45, -1), (5.45, -1), (5.95, 1), (7.55, 1), (8.0, 0))
    pace = keys(t, (0.3, 0), (0.6, 1), (1.75, 1), (1.98, 0), (2.42, 0), (2.7, 1), (5.2, 1), (5.48, 0),
                (5.92, 0), (6.2, 1), (7.35, 1), (7.6, 0))
    p = dict(x=x, turn=34 * way, spin=360 * 6 * t / 8.4)
    phase = gone / STRIDE
    for side, off in (("l", 0.0), ("r", 0.5)):
        u = (phase + off) % 1
        reach = STRIDE / 4
        step = reach - 4 * reach * u if u < .5 else -reach + 4 * reach * smooth((u - .5) * 2) / 2
        p[side + "x"] = step * way * pace
        p[side + "y"] = 0 if u < .5 else 20 * math.sin(2 * math.pi * (u - .5)) * pace
    beat = 2 * math.pi * phase
    bob = (1 - math.cos(2 * beat)) / 2 * pace
    sz = 1 + .035 * bob - .02 * pace
    p.update(lift=7 * bob, lean=5 * math.sin(beat) * pace + 2.5 * way * pace, sz=sz, sx=round_out(sz),
             ant=-9 * way * pace + 7 * math.sin(2 * beat - 1.0) * pace, blink=wink(t, 2.2, 5.7),
             gx=7 * way, gy=2 * abs(way))
    return p


def work(t):
    """At work in one place, for the strip of the notch, which has no room for a
    walk: the thread turns and the antenna nods."""
    return dict(spin=360 * 6 * t / 8.4, ant=6 * (1 - math.cos(2 * math.pi * 6 * t / 8.4)), blink=wink(t, 2.8, 7.0))


def jump(t, height=150, up=.34, air=.62):
    top = up + air
    u = (t - up) / air
    flying = 0 <= u <= 1
    lift = 4 * height * u * (1 - u) if flying else 0
    sz = keys(t, (0, 1), (up - .08, .76), (up + .06, 1.17), (up + air * .5, 1.06), (top - .05, 1.12), (top + .07, .72))
    if t > top + .07:
        sz = 1 - .28 * math.exp(-(t - top - .07) / .16) * math.cos(2 * math.pi * (t - top - .07) / .36)
    kick = math.sin(math.pi * u) if flying else 0
    return dict(lift=lift, sz=sz, sx=round_out(sz), lx=-10 * kick, rx=10 * kick, ly=-9 * kick, ry=-9 * kick,
                ant=keys(t, (0, 0), (up - .05, 12), (up + .15, -16), (top - .05, 14), (top + .1, -14), (top + .3, 0))
                + ring(t, top + .3, 8),
                gy=keys(t, (0, 0), (.2, 3), (up + .1, -7), (top - .1, 5), (top + .3, 0)),
                blink=wink(t, top + .06))


def duck(t):
    low = .62
    sz = keys(t, (0, 1), (.08, 1.05), (.24, low), (1.05, low), (1.35, .74), (1.75, .74), (1.95, 1.13))
    if t > 1.95:
        sz = 1 + .13 * math.exp(-(t - 1.95) / .16) * math.cos(2 * math.pi * (t - 1.95) / .36)
    return dict(sz=sz, sx=min(round_out(sz), 1.25), ly=0, ry=0,
                lx=keys(t, (.08, 0), (.24, -16), (1.75, -10), (1.95, 0)),
                rx=keys(t, (.08, 0), (.24, 16), (1.75, 10), (1.95, 0)),
                ant=keys(t, (.05, 0), (.26, 62), (1.05, 62), (1.35, 34), (1.75, 34), (1.95, -12), (2.15, 0))
                + ring(t, .26, 7) + ring(t, 2.15, 8),
                gx=keys(t, (.4, 0), (.55, -9), (.95, -9), (1.15, 9), (1.65, 9), (1.85, 0)),
                gy=keys(t, (.1, 0), (.3, -7), (1.8, -7), (2.0, 0)), blink=wink(t, .22, 1.05))


def roll(t):
    """One turn to the right. The yarn unwinds behind the ball, and winds up
    again when it rolls home."""
    turn = keys(t, (.42, 0), (1.75, 1), (2.95, 1), (4.2, 0))
    out = min(keys(t, (.22, 1), (.42, 0)), 1) if t < 1.2 else 0
    if 1.2 <= t < 3.6:
        out = keys(t, (1.75, 0), (1.98, 1.12), (2.12, 1), (2.75, 1), (2.93, 0))
    elif t >= 3.6:
        out = keys(t, (4.2, 0), (4.42, 1.12), (4.56, 1))
    crouch = keys(t, (0, 1), (.22, .86), (.42, 1.104))          # round while it rolls
    sz = crouch if t < 1.2 else 1.104
    if 1.2 <= t < 3.6:
        sz = keys(t, (1.75, 1.104), (1.95, .88), (2.15, 1.04), (2.32, 1), (2.7, 1), (2.82, .9), (2.95, 1.104))
    elif t >= 3.6:
        sz = keys(t, (4.2, 1.104), (4.4, .88), (4.6, 1.05), (4.8, 1))
    around = (sz - .9) / .204 if out < .5 else 0
    sx = round_out(sz) if out > .5 else 1 + (0.9195 - 1) * min(max(around, 0), 1)
    return dict(x=TURN * turn, roll=360 * turn, tail=turn, feet=max(min(out, 1.12), .001), reel=max(out, .02),
                lift=TUCK * (1 - min(out, 1)) * 1.0, sz=sz, sx=sx,
                lean=keys(t, (0, 0), (.22, -9), (.42, 0)) + ring(t, 1.75, 9, .42, .3)
                + (0 if t < 2.6 else keys(t, (2.6, 0), (2.8, 8), (2.95, 0))) - ring(t, 4.2, 9, .42, .3),
                ant=ring(t, 1.9, 18, .4, .3) - ring(t, 4.35, 18, .4, .3),
                gx=keys(t, (1.95, 0), (2.15, -10), (2.6, -10), (2.8, 0)), blink=wink(t, .3, 1.9, 4.38))


def shake(t):
    """The yarn is in a tangle: a fast shake, like a wet dog."""
    power = keys(t, (.1, 0), (.3, 1), (.8, 1), (1.15, 0))
    wag = math.sin(2 * math.pi * 6.5 * t)
    return dict(roll=13 * wag * power, turn=16 * math.sin(2 * math.pi * 6.5 * t - .6) * power,
                sz=1 - .05 * power, sx=1 + .035 * power,
                ant=-26 * math.sin(2 * math.pi * 6.5 * t - 1.1) * power + ring(t, 1.1, 12),
                blink=1 - .9 * keys(t, (.05, 0), (.2, 1), (1.0, 1), (1.2, 0)))


def nap(t):
    """Asleep: the ball sags, the antenna hangs, and the breath is slow."""
    breath = (1 - math.cos(2 * math.pi * t / 5)) / 2
    sz = .84 + .045 * breath
    return dict(sz=sz, sx=1.075 - .015 * breath, ant=66 - 5 * breath, blink=.09, lx=-7, rx=7,
                gy=5)


def needs_you(t):
    """Two hops to get your attention, then it waits."""
    a, b = jump(t, 52, .16, .30), jump(t - .62, 74, .16, .36)
    p = a if t < .62 else b
    p["bead"] = 1 + .3 * (math.exp(-((t - .3) / .16) ** 2) + math.exp(-((t - .96) / .18) ** 2))
    p["blink"] = 1
    return p


def reply_ready(t):
    """A hop with a full turn of the sparkles."""
    p = jump(t, 96, .2, .46)
    p["star"] = 1 + .35 * math.exp(-((t - .5) / .22) ** 2) + .25 * math.exp(-((t - 2.6) / .25) ** 2)
    return p


# name: (function, seconds, repeats without a jump, face)
MOVES = {
    "idle": (idle, 10.0, True, "Idle"), "walk": (walk, 8.4, True, "Working"), "work": (work, 8.4, True, "Working"),
    "jump": (jump, 1.9, False, "Idle"),
    "duck": (duck, 2.8, False, "Idle"), "roll": (roll, 5.2, False, "Idle"), "shake": (shake, 1.7, False, "Idle"),
    "nap": (nap, 5.0, True, "Asleep"), "needs-you": (needs_you, 2.8, False, "NeedsYou"),
    "reply-ready": (reply_ready, 4.0, False, "ReplyReady"),
}


def pose(name, t):
    move, seconds, loops, _ = MOVES[name]
    p = {**REST, **move(t)}
    if not loops:                                       # end exactly at rest
        k = smooth((seconds - t) / .3)
        p = {c: REST[c] + (v - REST[c]) * k for c, v in p.items()}
    return p


def table(name):
    n = round(MOVES[name][1] * FPS)
    rows = [pose(name, i / FPS) for i in range(n + 1)]
    return {c: [r[c] for r in rows] for c in REST}


def write(path):
    out = {"fps": FPS, "moves": {}}
    for name, (_, seconds, loops, _face) in MOVES.items():
        channels = {}
        for c, values in table(name).items():
            digits = 1 if c in ("x", "lift", "lx", "ly", "rx", "ry", "roll", "spin", "lean", "ant", "gx", "gy", "turn") else 3
            if max(abs(v - REST[c]) for v in values) > .5 * 10 ** -digits:
                channels[c] = [round(v, digits) + 0.0 for v in values]
        out["moves"][name] = {"seconds": seconds, "loops": loops, "channels": channels}
    text = json.dumps(out, separators=(",", ":"), sort_keys=True).replace(".0,", ",").replace(".0]", "]")
    json.loads(text)
    with open(path, "w") as f:
        f.write(text + "\n")
    return out


if __name__ == "__main__":
    done = write(sys.argv[1])
    for name, move in done["moves"].items():
        first = {c: v[0] - REST[c] for c, v in move["channels"].items() if abs(v[0] - REST[c]) > .02}
        last = {c: round(v[-1] - (v[0] if move["loops"] else REST[c]), 3) for c, v in move["channels"].items()}
        print(name, len(move["channels"]), "channels", "starts off rest:" if first else "", first or "",
              "ends off:", {c: v for c, v in last.items() if abs(v) > .02 and c not in ("spin",)})
