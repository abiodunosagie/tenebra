"""Renders every variant into a staging folder next to Tenebra's library, one folder per
wallpaper with light.jpg, dark.jpg and meta.json (written last). `install.sh` moves them in."""
import json, os, sys, time
from concurrent.futures import ProcessPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fluted  # noqa: E402

STAGE = os.path.expanduser("~/Library/Application Support/Tenebra/.fluted-staging")
SOURCE = "Fluted Glass"
MOTION_SOURCE = "Fluted Glass in Motion"


def meta(id, title, source, video=None):
    m = {"id": id, "title": title, "source": source, "light": "light.jpg", "dark": "dark.jpg"}
    if video:
        m["video"] = video
        m["light"] = m["dark"] = "poster.jpg"
    return m


def still(i):
    v = fluted.variants()[i]
    id = f"fluted-{v.slug}"
    d = f"{STAGE}/{id}"
    if os.path.exists(f"{d}/meta.json"):
        return id
    os.makedirs(d, exist_ok=True)
    fluted.save_still(v, d, 7680, 4320)
    json.dump(meta(id, v.title, SOURCE), open(f"{d}/meta.json", "w"), indent=2, sort_keys=True)
    return id


def video(i):
    v = fluted.variants()[i]
    id = f"fluted-motion-{v.slug}"
    d = f"{STAGE}/{id}"
    if os.path.exists(f"{d}/meta.json"):
        return id
    os.makedirs(d, exist_ok=True)
    fluted.save_video(v, f"{d}/loop.mp4", 7680, 4320, 40, 24)
    from PIL import Image
    import numpy as np
    img = fluted.render(v, 7680, 4320, phase=0.0, dark=True, seed=1)   # the loop's first frame
    Image.fromarray(np.clip(img * 255 + 0.5, 0, 255).astype(np.uint8)).save(f"{d}/poster.jpg", quality=93, subsampling=0)
    json.dump(meta(id, v.title, MOTION_SOURCE, "loop.mp4"), open(f"{d}/meta.json", "w"), indent=2, sort_keys=True)
    return id


if __name__ == "__main__":
    os.makedirs(STAGE, exist_ok=True)
    kind = sys.argv[1]
    jobs, fn, workers = (range(len(fluted.variants())), still, 10) if kind == "stills" else (range(len(fluted.variants())), video, 4)
    t = time.time()
    with ProcessPoolExecutor(workers) as ex:
        for id in ex.map(fn, jobs):
            print(f"{time.time() - t:6.0f}s {id}", flush=True)
