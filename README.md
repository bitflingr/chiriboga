# chiriboga

Chiriboga implements the game Android: Netrunner with an AI opponent.

This copy of the repository adds a self-contained way to run it locally: a Docker image
(nginx + php-fpm), a `docker-compose.yml`, a `Makefile` wrapping the common commands, and
`scripts/fetch-images.sh` to populate the card art that the repo intentionally does not
ship. See [Running locally](#running-locally) below; the original project README is kept
verbatim under [About Chiriboga](#about-chiriboga).

---

## Running locally

### Requirements

Everything runs inside the container except the image fetcher, which runs on the host.

| Tool | Why | Notes |
| --- | --- | --- |
| Docker + Compose | serves the app | the Makefile calls `docker-compose` (hyphenated), so you need Compose v1 or a `docker-compose` shim for v2 |
| `bash` | `scripts/fetch-images.sh` | works on macOS's stock bash 3.2 |
| `curl` | downloads the art | |
| `sips` **or** ImageMagick | JPEG → PNG conversion | `sips` ships with macOS; otherwise `brew install imagemagick` / `apt install imagemagick` |

No PHP, Node, or Go toolchain is needed on the host. The PHP in the repo is only
templating (cache-busting `?filemtime` query strings, includes, `?sets=` selection) — the
game itself is entirely clientside JavaScript.

### Quick start

```sh
make run
```

That fetches the card art, builds the image, and starts the server detached. Then open
<http://localhost:3000/>.

```sh
make halt        # stop and remove the container
```

### Makefile targets

| Target | What it does |
| --- | --- |
| `make fetch` | runs `scripts/fetch-images.sh` to populate `images/` |
| `make build` | `fetch`, then `docker-compose build` |
| `make run` | `fetch`, `build`, then `docker-compose up -d` on port 3000 |
| `make halt` | `docker-compose down` |

`fetch` is a prerequisite of both `build` and `run`, but make runs it only once per
invocation. It is also cheap to re-run: the script skips any file already on disk, so a
second `make run` re-fetches nothing.

### Card art

`images/` is gitignored and the repo ships no artwork — it is ~45MB and changes
independently of the code. `scripts/fetch-images.sh` reconstructs it from three sources:

1. **Card art** — `sets/*.js` gives every card an `imageFile: "<code>.png"`, where
   `<code>` is its NetrunnerDB printing code. The script greps those codes out of the set
   files (so new sets are picked up automatically), downloads the JPEGs from
   `card-images.netrunnerdb.com` at the `large` size (300×418, exactly what
   `cardrenderer.js` draws at), and converts them to the `.png` names the renderer asks
   for.
2. **jQuery UI theme icons** — the six `ui-icons_*.png` that `jquery/jquery-ui.css`
   references. These land in `jquery/images/`, because the CSS resolves `url("images/…")`
   relative to itself.
3. **Chiriboga's own UI art** — credit/click/trash icons, glows, menu portraits, card
   backs, and so on. This is the author's own work and is in no package repository, so it
   is mirrored from the author's live deployment at `https://chiriboga.sifnt.net.au`.
   That is a personal server: requests are paced and anything already on disk is skipped.
   Pass `UPSTREAM=` to opt out and supply those files yourself.

The asset list for step 3 is derived by grepping the code for image references rather
than hardcoded, so it stays honest as the UI changes. Downloads are checked by magic
bytes, so an HTML error page never lands on disk as a `.png`, and the script prints
anything still missing when it finishes.

Environment variables:

```sh
scripts/fetch-images.sh              # fetch what is missing
FORCE=1 scripts/fetch-images.sh      # re-download everything
HIRES=1 scripts/fetch-images.sh      # also mirror hi-res scans (~450MB)
UPSTREAM= scripts/fetch-images.sh    # skip the UI art mirror
NRDB_SIZE=medium scripts/fetch-images.sh
SLEEP_BETWEEN=0.5 scripts/fetch-images.sh   # pause between requests (default 0.1s)
```

`images/hires/` is optional: `cardrenderer.js` swaps in `images/hires/<code>.png` on card
zoom when present and falls back to the standard art otherwise. Upstream only has hi-res
scans for System Gateway (`30xxx`) and System Update 2021 (`31xxx`).

If you skip the fetch entirely the game still runs — every image just 404s.

### What the container is

| File | Role |
| --- | --- |
| `Dockerfile` | `php:8.4-fpm-alpine3.24` plus nginx and tini; copies the app to `/var/www/html` |
| `docker/nginx.conf` | serves static assets, hands `.php` to php-fpm on `127.0.0.1:9000` |
| `docker/entrypoint.sh` | runs php-fpm and nginx side by side under tini |
| `docker-compose.yml` | builds the image, publishes `3000:80`, bind mounts `./images` |
| `.dockerignore` | keeps `images/`, `setgen/`, `scripts/`, `docs/`, `.git` out of the build context |

A few details worth knowing:

- **tini is PID 1** so zombies get reaped and signals reach both processes.
  `entrypoint.sh` uses `wait -n`: if either php-fpm or nginx dies the container exits,
  and `restart: always` brings it back rather than leaving a half-dead app serving
  requests.
- **`images/` is bind mounted read-only**, not baked into the image, so the ~45MB of card
  art stays out of every layer and can be updated without a rebuild. `jquery/images/`
  *is* baked in — it is a small fixed dependency of `jquery-ui.css`, not game art.
- **The production `php.ini`** (opcache on, `display_errors` off) is moved into place at
  build time.
- **Caching and gzip** are on in nginx: assets matching `*.{js,css,png,…}` get
  `expires 30d`, which is safe because the PHP templates append `?filemtime` cache
  busters. Text assets are gzipped at level 5.
- **`setgen/` and dotfiles are denied** by nginx, and `docker/` is deleted from the web
  root after the COPY (it has to stay in the build context for the COPYs themselves).

To change the published port, edit the `ports:` mapping in `docker-compose.yml`.

### Entry points

| URL | Page |
| --- | --- |
| `/` → `index.php` | main menu: tutorials, prebuilt decks, deckbuilding |
| `/engine.php` | the game itself |
| `/decklauncher.php` | deckbuilder, then launches `engine.php` |

`engine.php` and `decklauncher.php` accept `?sets=` — a `-` separated list of files in
`sets/`, defaulting to `systemgateway-systemupdate2021-midnightsun`. For example
`engine.php?sets=systemgateway` restricts the card pool to System Gateway.
`engine.php?faceoff=true` runs AI vs AI. The `.html` files next to each `.php`
(`index.html`, `engine.html`, `decklauncher.html`) are redirect stubs kept for old
bookmarks.

### Without Docker

Any web server with PHP works — the `.php` files only need core PHP, no extensions.
Point the document root at the repo, run `scripts/fetch-images.sh` first, and browse to
`index.php`.

### Building the docs

```sh
documentation build *.js -f html -o docs
```

---

## About Chiriboga

Chiriboga implements the game Android: Netrunner with an AI opponent.
Under GPL 3.0 license.

Implementation is Javascript and runs fully clientside.
Uses these libraries: jquery, pixijs, pixi-particles, lz-string, seedrandom.

Documentation can be built using documentation.js with this command:
documentation build *.js -f html -o docs

This project has evolved over time. Originally it was a command-line style implementation (an in-browser console with text commands) of a subset of the cards in the FFG Core set. The approach was very experimental with no design or end goal in mind. At one point, training a DQN (Reinforcement Learning AI) was attempted and abandoned. Later a graphical interface was developed using pixi.js, during which the System Gateway set was released. Vestigial remnants of those older stages can probably still be found in the code.

Implements all cards in Null Signal Games' System Gateway and System Update 2021 sets. Chiriboga is not endorsed by Null Signal Games.

Netrunner and Android are trademarks of Fantasy Flight Publishing, Inc. and/or Wizards of the Coast LLC.
Chiriboga is not affiliated with Fantasy Flight Games or Wizards of the Coast.

...but who ordered him to wear that hat?
