#!/usr/bin/env python3
"""Compares two landmarks.json files of the same clip frame by frame.

    Tools/compare-landmarks.py <web.json> <ios.json>

Prints how often each side found a pose, how far the shared landmarks sit
apart (in normalized frame units), and how visibility differs: the measured
cause when the two apps disagree on a clip.
"""
import json, sys, statistics as st
a = json.load(open(sys.argv[1])); b = json.load(open(sys.argv[2]))
fa, fb = a["frames"], b["frames"]
print(f"size   web {a['width']}x{a['height']}  ios {b['width']}x{b['height']}")
print(f"frames web {len(fa)}  ios {len(fb)}  same timestamps: {[f['t_ms'] for f in fa] == [f['t_ms'] for f in fb]}")
n = min(len(fa), len(fb))
pa = sum(1 for f in fa if f["landmarks"]); pb = sum(1 for f in fb if f["landmarks"])
both = [(x["landmarks"], y["landmarks"]) for x, y in zip(fa, fb) if x["landmarks"] and y["landmarks"]]
only_a = sum(1 for x, y in zip(fa, fb) if x["landmarks"] and not y["landmarks"])
only_b = sum(1 for x, y in zip(fa, fb) if y["landmarks"] and not x["landmarks"])
print(f"pose   web {pa} ({100*pa/len(fa):.0f}%)  ios {pb} ({100*pb/len(fb):.0f}%)  both {len(both)}  web only {only_a}  ios only {only_b}")
for name in ["l_shoulder", "r_shoulder", "l_hip", "r_hip", "l_wrist", "r_wrist"]:
    d = [((x[name]["x"]-y[name]["x"])**2 + (x[name]["y"]-y[name]["y"])**2) ** 0.5 for x, y in both]
    dv = [abs(x[name]["visibility"]-y[name]["visibility"]) for x, y in both]
    va = sum(1 for x, _ in both if x[name]["visibility"] > 0.5); vb = sum(1 for _, y in both if y[name]["visibility"] > 0.5)
    if d:
        d.sort(); dv.sort()
        print(f"{name:11s} distance median {st.median(d):.4f} p90 {d[int(.9*len(d))]:.4f} max {d[-1]:.4f} | visibility diff median {st.median(dv):.3f} p90 {dv[int(.9*len(dv))]:.3f} | visible>0.5 web {va} ios {vb}")
