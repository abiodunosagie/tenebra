# Ambient Glass wallpapers

`ambient.py` renders deep, dark light fields (slow smoke, aurora curtains, an eclipse ring,
light shafts, drifting orbs, silk ribbons, dunes, a horizon glow, a low bloom, a rising band)
behind panes of glass (reeded in three widths, slanted, curved, horizontal, rain, frosted, or
clear). Each colour channel refracts a little differently, so rib edges carry a faint fringe.
Fields with fine lines only sit behind glass that keeps lines whole (see `GLASS_FOR`).

50 designs (10 palettes x 5 lights each), every one at 7680 x 4320:
- a still in dark and light (room "Ambient Glass")
- a seamless 30 s loop, 24 fps, 10-bit HEVC (room "Ambient Glass in Motion"); every second
  frame is rendered and the ones between are blended, which is invisible at this speed.

    python3 -I ambient.py sheet out.jpg      # small contact sheet of all 50
    python3 -I build_all.py stills           # about 1.5 minutes
    python3 -I build_all.py videos           # a few hours on 10 cores

Output goes to `~/Library/Application Support/Tenebra/.ambient-staging/`; move each folder into
the library and relaunch Tenebra. Needs numpy, scipy, Pillow and ffmpeg (hevc_videotoolbox).
`../fluted/` is the first, simpler set.
