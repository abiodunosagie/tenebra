# Fluted Glass wallpapers

`fluted.py` renders reeded (fluted) glass in front of soft coloured light: each vertical rib is a
small lens that shows a flipped, widened slice of the light behind it. Ten palettes, eight
layouts and seven kinds of glass make 50 stills, each in a dark and a light version, plus six
seamless moving loops (the light drifts behind fixed glass, one full cycle per loop).

    python3 -I fluted.py list
    python3 -I build_all.py stills    # 50 x (dark.jpg + light.jpg), 7680 x 4320
    python3 -I build_all.py videos    # 6 x loop.mp4, 3840 x 2160, 24 fps, 40 s, 10-bit HEVC

Output goes to `~/Library/Application Support/Tenebra/.fluted-staging/<id>/` with meta.json
written last; move each folder into the library and relaunch Tenebra. Stills land in the room
"Fluted Glass", loops in "Fluted Glass in Motion". Needs numpy, scipy, Pillow and ffmpeg.
