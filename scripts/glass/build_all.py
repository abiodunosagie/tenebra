"""Renders every Ambient Glass design into a staging folder next to Tenebra's library: a still
(dark.jpg, light.jpg) and a moving loop (loop.mp4 with poster.jpg), all 7680 x 4320. meta.json is
written last, so a half-rendered folder is never picked up. Move the folders into the library."""
import json, os, shutil, sys, time
from concurrent.futures import ProcessPoolExecutor
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ambient  # noqa: E402

STAGE = os.path.expanduser("~/Library/Application Support/Tenebra/.ambient-staging")
W, H = 7680, 4320


def write_meta(folder, meta):
    with open(f"{folder}/meta.json", "w") as f:
        json.dump(meta, f, indent=2, sort_keys=True)


def still(i):
    d = ambient.designs()[i]
    id = f"glass-{d.slug}"
    folder = f"{STAGE}/{id}"
    if not os.path.exists(f"{folder}/meta.json"):
        os.makedirs(folder, exist_ok=True)
        ambient.save_still(d, folder, W, H)
        write_meta(folder, {"id": id, "title": d.title, "source": "Ambient Glass", "light": "light.jpg", "dark": "dark.jpg"})
    return id


def video(i):
    d = ambient.designs()[i]
    id = f"glass-motion-{d.slug}"
    folder = f"{STAGE}/{id}"
    if not os.path.exists(f"{folder}/meta.json"):
        os.makedirs(folder, exist_ok=True)
        ambient.save_video(d, f"{folder}/loop.mp4", W, H, 30, 24)
        # The poster is the loop's first frame (macOS shows it on the lock screen).
        shutil.copyfile(f"{STAGE}/glass-{d.slug}/dark.jpg", f"{folder}/poster.jpg")
        write_meta(folder, {"id": id, "title": d.title, "source": "Ambient Glass in Motion",
                            "light": "poster.jpg", "dark": "poster.jpg", "video": "loop.mp4"})
    return id


if __name__ == "__main__":
    os.makedirs(STAGE, exist_ok=True)
    kind = sys.argv[1]
    fn = still if kind == "stills" else video
    t = time.time()
    with ProcessPoolExecutor(10) as ex:
        for id in ex.map(fn, range(len(ambient.designs()))):
            print(f"{time.time() - t:7.0f}s {id}", flush=True)
