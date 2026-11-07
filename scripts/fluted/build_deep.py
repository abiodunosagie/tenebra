"""Renders the Deep Fluted Glass set at 8K into a staging folder next to Tenebra's library: one
folder per wallpaper with wallpaper.jpg and meta.json (written last, so a half-rendered folder
is never picked up). Dark only: meta.json points both appearances at the same picture.

    python3 -I build_deep.py stills     # 50 stills
    python3 -I build_deep.py videos     # 50 seamless 8K loops, 4 at a time
"""
import json, os, sys, time
from concurrent.futures import ProcessPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import deep  # noqa: E402

STAGE = os.path.expanduser("~/Library/Application Support/Tenebra/.fluted-staging")
SOURCE = "Fluted Glass"
MOTION_SOURCE = "Fluted Glass in Motion"
W, H = 7680, 4320


def write_meta(d, id, title, source, picture, video=None):
    m = {"id": id, "title": title, "source": source, "light": picture, "dark": picture}
    if video:
        m["video"] = video
    json.dump(m, open(f"{d}/meta.json", "w"), indent=2, sort_keys=True)


def still(i):
    v = deep.variants()[i]
    id = f"fluted-deep-{v.slug}"
    d = f"{STAGE}/{id}"
    if not os.path.exists(f"{d}/meta.json"):
        os.makedirs(d, exist_ok=True)
        deep.save_still(v, f"{d}/wallpaper.jpg", W, H)
        write_meta(d, id, v.title, SOURCE, "wallpaper.jpg")
    return id


def video(i):
    v = deep.variants()[i]
    id = f"fluted-deep-motion-{v.slug}"
    d = f"{STAGE}/{id}"
    if not os.path.exists(f"{d}/meta.json"):
        os.makedirs(d, exist_ok=True)
        deep.save_video(v, f"{d}/loop.mp4", W, H, 40, 24)
        deep.save_still(v, f"{d}/poster.jpg", W, H)   # phase 0, the loop's first frame
        write_meta(d, id, v.title, MOTION_SOURCE, "poster.jpg", "loop.mp4")
    return id


if __name__ == "__main__":
    os.makedirs(STAGE, exist_ok=True)
    fn, workers = (still, 6) if sys.argv[1] == "stills" else (video, 4)
    t = time.time()
    with ProcessPoolExecutor(workers) as ex:
        for id in ex.map(fn, range(len(deep.variants()))):
            print(f"{time.time() - t:6.0f}s {id}", flush=True)
