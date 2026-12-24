# Leech

A native Mac app that pulls video and audio off the web: a front end for yt-dlp, with ffmpeg for the cutting and converting. Written in Blood (pre-alpha; version pinned in `package.blood`). It looks like blood: a near-black wine background, deep red liquid that moves with the queue, bone-white text.

## Commands

- `just test`: all tests. `just check`: types only.
- `just run`: runs the app from source. `just build`: `build/leech`.
- `just shots`: renders the stills into `docs/shots` without opening a window. Look at them after every change to the layout or the liquid.
- `just bundle`: builds `dist/Leech.app` and signs it ad hoc.
- `just icon`: redraws `assets/icon.icns` and `docs/icon.png` from `scripts/icon.swift`.
- `just tag [patch|minor|major]`: bumps the version in `package.blood`, updates `CHANGELOG.md`, commits, tags and pushes. The tag starts the Release workflow, which publishes the zip and updates the cask in `blankeos/homebrew-tap` (it needs the repo secret `HOMEBREW_TAP_TOKEN`). From a clean `main` only.
- `just publish`: publishes the checked-out tag from this Mac, when GitHub has no Mac runner free.
- `just promo`: renders the promo film from `promo/`.

Blood lives in `~/.blood/bin`; the justfile and the scripts add it to the PATH.

Trying the real thing without a hand on it (`build/leech` takes these):

- `--home DIR`: settings, queue and helpers live in `DIR` instead of Application Support.
- `LINK... --leave`: downloads the links and quits. Fetches yt-dlp first when there is none.
- `--watch DIR`: runs everything for real but draws off screen, so no window opens. With it, `--press "2:Shot=start 4:PauseAll 6:Shot=paused 9:Quit"` sends presses at those seconds: the same messages a click sends (see `press_of` in `main.blood`), `Shot=name` saves `DIR/name.png`, `Calm` turns Reduce Motion on.

## Files

One file per concern. Tests sit beside the file they test, as `name_tests.blood`.

What a download is:

- `knobs.blood`: the choices a download carries.
- `job.blood`: a job and its stages.
- `queue.blood`: the queue and the scheduler.
- `store.blood`: persistence.
- `presets.blood`: the presets.
- `template.blood`: file names.

Talking to yt-dlp:

- `args.blood`: the arguments for yt-dlp and ffmpeg.
- `progress.blood`, `faults.blood`, `meta.blood`, `urls.blood`: reading what yt-dlp prints.
- `engine.blood`: running the child processes.

The app:

- `app.blood`: the app's state and messages. Pure.
- `face.blood` and the other UI files: the link bar, the rows, the footer.
- `theme.blood`: the palette and the shared controls.
- `human.blood`: numbers as words.
- `sim.blood`, `blood.blood`, `liquid.blood`: the liquid, its shader and the GPU binding.
- `main.blood`: the window loop. `shots.blood`: the stills. `desk.blood`: the doors to the Mac helpers.
- `mac/*.m`: thin Objective-C glue. Every symbol starts with `leech_`.

## Rules

- Blood has one namespace. A private helper's name must be unique across all files, so name it after its file's concern.
- Logic stays pure and tested. The window loop only executes what the state asks for.
- Arguments are always arrays. Never build a command line as a string, never go through a shell.
- Never log cookies, and never show them in an error.
- A new C function must start with `leech_`, or be listed under `symbols` in `package.blood`.
- The app is not sandboxed: it runs child processes and downloads its helper. Keep both in `engine.blood`.
- Test with `just test` before every commit. After a change to what is drawn, look at `just shots`.
