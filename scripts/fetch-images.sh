#!/usr/bin/env bash
#
# Populate images/ with the card art Chiriboga expects.
#
# The repo gitignores images/ and ships no artwork, but the card filenames are
# derivable: sets/*.js give each card an `imageFile: "<code>.png"` where <code>
# is its NetrunnerDB printing code. This fetches those from NetrunnerDB and
# converts them to the .png names the renderer asks for.
#
# It also grabs the six jQuery UI theme icons, which are a plain dependency of
# jquery/jquery-ui.css.
#
# The bespoke Chiriboga UI art (credit.png, glow_*.png, menu portraits, card
# backs, ...) is the author's own work and is in no package repository, but the
# author's live deployment serves it, so we mirror it from there. That is a
# personal server: the fetch is rate limited and skips anything already on disk.
# Set UPSTREAM= (empty) to opt out and supply those files yourself.
#
# Usage:
#   scripts/fetch-images.sh            # fetch what is missing
#   FORCE=1 scripts/fetch-images.sh    # re-download everything
#   HIRES=1 scripts/fetch-images.sh    # also pull hi-res scans (~450MB)
#   UPSTREAM= scripts/fetch-images.sh  # skip the UI art mirror
#   NRDB_SIZE=medium scripts/fetch-images.sh
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IMAGES="$ROOT/images"
JQUERY_IMAGES="$ROOT/jquery/images"

# large is 300x418, which is exactly the card size cardrenderer.js draws at.
NRDB_SIZE="${NRDB_SIZE:-large}"
NRDB_BASE="https://card-images.netrunnerdb.com/v1/${NRDB_SIZE}"
JQUERY_UI_VERSION="1.13.1"
JQUERY_UI_BASE="https://code.jquery.com/ui/${JQUERY_UI_VERSION}/themes/base/images"
FORCE="${FORCE:-0}"

# The author's own deployment (the repo's homepage), which serves the UI art.
# No colon in the expansion, so `UPSTREAM=` explicitly disables the stage.
UPSTREAM="${UPSTREAM-https://chiriboga.sifnt.net.au}"

# Hi-res scans are ~2.7MB each and exist only for System Gateway (30xxx) and
# System Update 2021 (31xxx) — roughly 450MB for the set, so opt in explicitly.
HIRES="${HIRES:-0}"

# Courtesy pause between requests; NetrunnerDB serves these for free.
SLEEP_BETWEEN="${SLEEP_BETWEEN:-0.1}"

log()  { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

# --- jpeg -> png conversion ------------------------------------------------
# NetrunnerDB serves JPEG; the renderer asks for .png by name. Rather than lie
# about the extension, convert properly.
if command -v sips >/dev/null 2>&1; then
	CONVERTER=sips
elif command -v magick >/dev/null 2>&1; then
	CONVERTER=magick
elif command -v convert >/dev/null 2>&1; then
	CONVERTER=convert
else
	die "need sips (macOS) or ImageMagick to convert JPEG to PNG. Try: brew install imagemagick"
fi

to_png() {
	case "$CONVERTER" in
		sips)    sips -s format png "$1" --out "$2" >/dev/null 2>&1 ;;
		magick)  magick "$1" "$2" >/dev/null 2>&1 ;;
		convert) convert "$1" "$2" >/dev/null 2>&1 ;;
	esac
}

# Magic-byte checks, so an HTML error page never lands on disk as a .png.
is_jpeg() { [ "$(od -An -tx1 -N2 "$1" | tr -d ' \n')" = "ffd8" ]; }
is_png()  { [ "$(od -An -tx1 -N4 "$1" | tr -d ' \n')" = "89504e47" ]; }

# UI art is a mix of png, jpg and ico.
is_image() {
	local magic
	magic="$(od -An -tx1 -N4 "$1" | tr -d ' \n')"
	case "$magic" in
		89504e47*) return 0 ;;  # png
		ffd8*)     return 0 ;;  # jpeg
		47494638*) return 0 ;;  # gif
		00000100*) return 0 ;;  # ico
		*)         return 1 ;;
	esac
}

TMPDIR_="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_"' EXIT

fetch() { # fetch <url> <dest-file>
	curl -sSfL --max-time 60 --retry 3 --retry-delay 2 \
		-A "chiriboga-fetch-images/1.0" \
		-o "$2" "$1"
}

# --- card art --------------------------------------------------------------
mkdir -p "$IMAGES"

# sets/*.js is the source of truth, so new sets are picked up automatically.
# Numeric codes only: `Corp_back.png` also appears as an imageFile but is UI art.
# (read loops rather than mapfile, so this still runs on macOS's bash 3.2)
CODES=()
while IFS= read -r code; do
	CODES+=("$code")
done < <(
	grep -hoE 'imageFile:[[:space:]]*"[0-9]+\.png"' "$ROOT"/sets/*.js |
		grep -oE '[0-9]+' | sort -u
)
[ "${#CODES[@]}" -gt 0 ] || die "no card codes found in $ROOT/sets/*.js"

log "Fetching ${#CODES[@]} card images (${NRDB_SIZE}) into images/"

got=0 skipped=0 failed=0
failed_codes=()

for code in "${CODES[@]}"; do
	dest="$IMAGES/$code.png"
	if [ -s "$dest" ] && [ "$FORCE" != "1" ]; then
		skipped=$((skipped + 1))
		continue
	fi

	tmp="$TMPDIR_/$code.jpg"
	if ! fetch "$NRDB_BASE/$code.jpg" "$tmp"; then
		warn "download failed: $code"
		failed=$((failed + 1)); failed_codes+=("$code")
		continue
	fi
	if ! is_jpeg "$tmp"; then
		warn "not a JPEG, skipping: $code"
		failed=$((failed + 1)); failed_codes+=("$code")
		continue
	fi
	if ! to_png "$tmp" "$TMPDIR_/$code.png"; then
		warn "conversion failed: $code"
		failed=$((failed + 1)); failed_codes+=("$code")
		continue
	fi

	mv "$TMPDIR_/$code.png" "$dest"
	got=$((got + 1))
	# Redraw in place on a terminal; stay quiet when piped to a log.
	[ -t 1 ] && printf '\r  downloaded %d, skipped %d, failed %d' "$got" "$skipped" "$failed"
	sleep "$SLEEP_BETWEEN"
done
[ -t 1 ] && printf '\r'
printf '  downloaded %d, skipped %d, failed %d\n' "$got" "$skipped" "$failed"

if [ "${#failed_codes[@]}" -gt 0 ]; then
	warn "failed codes: ${failed_codes[*]}"
fi

# --- jQuery UI theme icons -------------------------------------------------
# jquery/jquery-ui.css resolves url("images/...") relative to itself, so these
# belong in jquery/images/, not the top-level images/.
mkdir -p "$JQUERY_IMAGES"
log "Fetching jQuery UI ${JQUERY_UI_VERSION} theme icons into jquery/images/"

UI_ICONS=()
while IFS= read -r icon; do
	UI_ICONS+=("$icon")
done < <(
	grep -oE 'images/ui-icons_[A-Za-z0-9_]+\.png' "$ROOT/jquery/jquery-ui.css" |
		sed 's|^images/||' | sort -u
)

for icon in ${UI_ICONS[@]+"${UI_ICONS[@]}"}; do
	dest="$JQUERY_IMAGES/$icon"
	if [ -s "$dest" ] && [ "$FORCE" != "1" ]; then
		continue
	fi
	tmp="$TMPDIR_/$icon"
	if fetch "$JQUERY_UI_BASE/$icon" "$tmp" && is_png "$tmp"; then
		mv "$tmp" "$dest"
		log "  $icon"
	else
		warn "could not fetch $icon"
	fi
done

# --- Chiriboga's own UI art ------------------------------------------------
# Derived from the code rather than hardcoded, so the list stays honest.
UI_ASSETS=()
while IFS= read -r asset; do
	UI_ASSETS+=("$asset")
done < <(
	{
		# Quoted literals. The leading slash is optional: manifest.json refers
		# to "/images/icons-192.png" while everything else is relative.
		grep -rhoE "[\"']/?images/[A-Za-z0-9_./-]+\.(png|jpg|jpeg|gif|ico)" \
			--include='*.js' --include='*.php' --include='*.css' \
			--include='*.json' --include='*.html' "$ROOT"

		# utility.js Iconify() concatenates these rather than writing them out:
		#   '<img src="images/NISEI_CREDIT' + colorStr + '.png" ...>'
		# where colorStr is "" or "_black", so there is no literal to grep for.
		for icon in NISEI_CREDIT NISEI_CLICK NISEI_TRASH; do
			echo "images/$icon.png"
			echo "images/${icon}_black.png"
		done
	} 2>/dev/null |
		tr -d "\"'" | sed 's|^/||; s|^images/||' |
		grep -vE '^[0-9]+\.png$' |          # card art, handled above
		grep -vE '^ui-icons_' |             # jQuery UI, handled above
		grep -vE '^hires/' |                # optional, see note below
		sort -u
)

if [ -n "$UPSTREAM" ]; then
	log "Fetching UI art from ${UPSTREAM}"
	ui_got=0 ui_skipped=0 ui_failed=0
	for asset in ${UI_ASSETS[@]+"${UI_ASSETS[@]}"}; do
		dest="$IMAGES/$asset"
		if [ -s "$dest" ] && [ "$FORCE" != "1" ]; then
			ui_skipped=$((ui_skipped + 1))
			continue
		fi
		tmp="$TMPDIR_/ui_$asset"
		if fetch "$UPSTREAM/images/$asset" "$tmp" && is_image "$tmp"; then
			mv "$tmp" "$dest"
			ui_got=$((ui_got + 1))
		else
			warn "could not fetch $asset"
			ui_failed=$((ui_failed + 1))
		fi
		sleep "$SLEEP_BETWEEN"
	done
	log "  downloaded $ui_got, skipped $ui_skipped, failed $ui_failed"
else
	log "Skipping UI art (UPSTREAM is empty)"
fi

# --- optional hi-res scans -------------------------------------------------
# cardrenderer.js swaps in images/hires/<code>.png on card zoom when present.
# Upstream only has these for System Gateway and System Update 2021.
if [ "$HIRES" = "1" ] && [ -n "$UPSTREAM" ]; then
	mkdir -p "$IMAGES/hires"
	log "Fetching hi-res scans (large: ~2.7MB each)"
	hi_got=0 hi_skipped=0 hi_absent=0
	for code in "${CODES[@]}"; do
		case "$code" in
			30*|31*) ;;            # available upstream
			*) hi_absent=$((hi_absent + 1)); continue ;;
		esac
		dest="$IMAGES/hires/$code.png"
		if [ -s "$dest" ] && [ "$FORCE" != "1" ]; then
			hi_skipped=$((hi_skipped + 1))
			continue
		fi
		tmp="$TMPDIR_/hires_$code.png"
		if fetch "$UPSTREAM/images/hires/$code.png" "$tmp" && is_png "$tmp"; then
			mv "$tmp" "$dest"
			hi_got=$((hi_got + 1))
			[ -t 1 ] && printf '\r  downloaded %d, skipped %d' "$hi_got" "$hi_skipped"
		else
			hi_absent=$((hi_absent + 1))
		fi
		sleep "$SLEEP_BETWEEN"
	done
	[ -t 1 ] && printf '\r'
	printf '  downloaded %d, skipped %d, unavailable %d\n' "$hi_got" "$hi_skipped" "$hi_absent"
fi

# --- report what is still missing ------------------------------------------
missing=()
for asset in ${UI_ASSETS[@]+"${UI_ASSETS[@]}"}; do
	[ -s "$IMAGES/$asset" ] || missing+=("$asset")
done

echo
if [ "${#missing[@]}" -eq 0 ]; then
	log "All referenced UI assets are present."
else
	log "Still missing ${#missing[@]} UI asset(s):"
	printf '    %s\n' "${missing[@]}"
fi

if [ "$HIRES" != "1" ]; then
	echo
	log "images/hires/ not fetched. It is optional — cardrenderer.js falls back to"
	log "the standard art on zoom. Re-run with HIRES=1 to mirror it (~450MB, and"
	log "only System Gateway / System Update 2021 have it upstream)."
fi
