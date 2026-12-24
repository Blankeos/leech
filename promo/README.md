# The promo film

A 27 second film for posts: 1920×1080, 60 frames a second, H.264 and AAC.

- `index.html` draws any frame from its number: a WebGL shader for everything with depth (the drop, the logo tile, the vial, the liquid beam, the leaning window, the tiles) and a canvas on top for the words and the wipes. Its `CUES` list holds every moment something lands.
- `render.mjs` drives headless Chrome and pipes the frames into ffmpeg. No frames are kept. `STILLS=120,600 node promo/render.mjs ASSETS OUT` writes single frames for a look first.
- `sound.py` writes the sound from the same `CUES`, on a half-second beat: a felted piano, low purring rolls on whatever travels or fills, and round thumps (often in pairs) on whatever lands. All of it is synthesised from sines and noise. Nothing is sampled.
- `check_sound.py` checks a mix against the thumps the score placed: each one heard on its cue, and still heard with everything under 200 Hz taken away.

What is real and what is drawn for the film:

- The window scene is real footage: frames the app draws itself with `leech --film`.
- The liquid beam close-up is drawn by the film, on the same spring as the app (`surge.blood`, same numbers, same fixed step).
- Everything else is made for the film.

```sh
just promo            # writes dist/leech-promo.mp4
```

It needs Google Chrome, node, python3 and ffmpeg. Nothing is fetched from the network.
