"""Print a fake GPS walk along the demo line (start 53.7611,-0.3650, bearing 295)
with known sideways offsets, as 'lat,lon' waypoints for `simctl location start`."""
import math
R = 6371008.8
S = (53.7611, -0.3650)
B = 295.0

def dest(lat, lon, brg, d):
    p1, l1, t, dd = math.radians(lat), math.radians(lon), math.radians(brg), d / R
    p2 = math.asin(math.sin(p1)*math.cos(dd) + math.cos(p1)*math.sin(dd)*math.cos(t))
    l2 = l1 + math.atan2(math.sin(t)*math.sin(dd)*math.cos(p1), math.cos(dd) - math.sin(p1)*math.sin(p2))
    return math.degrees(p2), math.degrees(l2)

def bearing(a, b):
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    dl = math.radians(b[1] - a[1])
    y = math.sin(dl)*math.cos(p2)
    x = math.cos(p1)*math.sin(p2) - math.sin(p1)*math.cos(p2)*math.cos(dl)
    return math.degrees(math.atan2(y, x)) % 360

def offset(along):
    # metres right of the line (+) or left (-), by distance along it
    if along < 1000: return 0
    if along < 2000: return 10
    if along < 3000: return 35
    if along < 4000: return -20
    return 0

pts = []
for i in range(0, 41):
    d = i * 150.0
    p = dest(*S, B, d)
    q = dest(*S, B, d + 20)
    b = bearing(p, q)
    o = offset(d)
    p2 = dest(*p, b + 90, o) if o >= 0 else dest(*p, b - 90, -o)
    pts.append(f"{p2[0]:.7f},{p2[1]:.7f}")
print(" ".join(pts))
