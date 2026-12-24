# The promo film

A 26 second film for posts: 1920×1080, 30 frames a second, H.264 and AAC.

- `index.html` draws any frame from its number on a canvas.
- `render.mjs` drives headless Chrome and pipes the frames into ffmpeg. No frames are kept.
- `sound.py` writes the sound bed. Nothing in it is sampled.

The queue scene is real footage: frames the app draws itself with `leech --film`.

```sh
just promo            # writes dist/leech-promo.mp4
```

It needs Google Chrome, node, python3 and ffmpeg.
