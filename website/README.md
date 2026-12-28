# ECC website

Open `index.html` directly or run the following from this directory and visit
[the local preview](http://127.0.0.1:8765/).

```sh
python3 -m http.server 8765 --bind 127.0.0.1
```

No build, accounts, or network assets are required. Only the two links to prerequisite documentation go off site. The handoff prompts are plain text with optional clipboard buttons.

## Reading paths

- `index.html` introduces ECC, the “No hooks, thanks.” illustration, defaults, the handoff story and updates.
- `how-it-works.html` follows one task through a command, a skill, and a report.
- `get-started.html` covers the shell, permissions, and optional agents.
- `handoff.html` contains the example report and two copyable prompts.
- `office.html` lets visitors choose four short animated stories. Each has a working text link with JavaScript disabled.

## Updating the site

Add a dated article with a unique ID under `#updates` in `index.html`. The getting-started instructions assume readers already have a checkout. Add an RSS feed only after the site has a permanent public origin.

Run `node tests/site.cjs` for the five pages. Run `node tests/office.cjs` for playback, keyboard control, phone layout, the gap between shifts, reduced motion and the text fallback. Both run offline in isolated Chromium and Firefox contexts. The test suite needs the optional Playwright installation in the parent repository, which the site itself does not need.

## Assets and provenance

The graphite illustrations were generated with ChatGPT image generation using the supplied art direction and original courier characters. The downloaded PNGs were encoded as WebP. The static illustration in `assets/no-hooks.webp` is an original office parody of Hellraiser. Its pin-studded supply clerk offers two hooks to an ECC courier.

ChatGPT generated the empty room in `assets/office.webp`. FFmpeg encoded both the room and the hooks illustration. The two moving couriers are original SVG drawings in `office-couriers.js`. The paths, props and live labels in `office.html` and `office.js` tell the stories independently of the background.

The terminal mark, pencil line and paper texture are original SVG markup.

The unmodified Latin variable WOFF2 files come from Fontsource 6.0.1 via jsDelivr. Each is distributed under the SIL Open Font License 1.1. Copyright and license notices accompany the fonts.

| Font | Source | Notice |
| --- | --- | --- |
| Newsreader | [Fontsource](https://cdn.jsdelivr.net/npm/@fontsource-variable/newsreader@6.0.1/files/newsreader-latin-wght-normal.woff2) | [License](assets/fonts/newsreader-LICENSE.txt) |
| Source Sans 3 | [Fontsource](https://cdn.jsdelivr.net/npm/@fontsource-variable/source-sans-3@6.0.1/files/source-sans-3-latin-wght-normal.woff2) | [License](assets/fonts/source-sans-3-LICENSE.txt) |
| Caveat | [Fontsource](https://cdn.jsdelivr.net/npm/@fontsource-variable/caveat@6.0.1/files/caveat-latin-wght-normal.woff2) | [License](assets/fonts/caveat-LICENSE.txt) |
