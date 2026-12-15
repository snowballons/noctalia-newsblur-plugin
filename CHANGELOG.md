# Changelog

All notable changes to the NewsBlur plugin are recorded here.
Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Fixed

- An invalid `server` setting is now an error instead of a silent fallback to
  `newsblur.com`. Requests and sign-in stop before a credential leaves the
  process, and the footer shows the configuration error.
- A session is bound to the server that issued it. Changing the server, or
  restoring a session that belongs to another server, signs the account out and
  clears its cache, queued marks and backoff state before any request runs.
- Queue marks are acknowledged by id, so a response for an older request cannot
  delete the newer read/unread or star/unstar the user made while it was in
  flight.
- Sign-in credentials no longer stay in plugin state: `nb.cmd` is cleared before
  a handler runs. Password sign-in checks the dispatch result, cleans its temp
  files on refusal or error, and never calls back twice.
- A settings change no longer turns an expired session back into "signed in".

### Changed

- The HTTPS server rules live in `lib/http.luau` and are shared by the request,
  auth and session layers. `http.send` refuses any origin that is not a plain
  HTTPS URL as a last guard.
- CI installs a pinned, SHA-256-verified Luau release instead of the latest one.

## [0.2.0] — 2026-12-10

### Added

- **Reader panel** (880 × 620): story list on the left, article on the right.
  Reached with `r` from the quick panel or a right-click on the bar widget or
  shortcut tile. Selection previews after 200 ms and marks read on the same
  one-second dwell as the quick panel. Keeps its own page and article state
  independently of the quick panel.
- **`/nb` launcher provider**: fuzzy feed search, tab shortcuts on an empty
  query, and a navigation handoff consumed by both panels.
- **Control-center shortcut tile**: click opens the quick panel, right-click
  opens the reader panel.
- **Mark feed older as read** with a confirmation dialog showing the count of
  stories that will be affected.
- **Copy link** added to the story context menu.
- **Focus notifications**: one toast when new Focus stories arrive, showing
  title and feed names with Open and Mark read actions. Never fires on the
  first sync after boot, sign-in or resume; at most once per 30 minutes.
- **Free-account default view**: a free account opening the quick panel is
  redirected to the first feed with unread stories instead of the paywalled
  river.
- **Focus fallback for free accounts**: polls the unread hash set and merges
  per-feed Focus stories by hash when the river Focus endpoint is paywalled.
- **Offline mock runtime** (`tools/mock_runtime.lua`): drives the real service
  and panel entries under Lua 5.4, covering cookie validation, counts, Markdown
  conversion, optimistic read/save, queue replay across a restart, free-river
  paywall, 429 backoff, and silent auth failure.

### Fixed

- Story rows with non-table children caused a render error; children are now
  validated before the tree is built.
- Feed data was lost across a restart: the host JSON encoder drops
  integer-keyed tables, so feeds are now keyed by string with legacy numeric
  lookup preserved.
- Panels looked frozen after a click or key press until closed and reopened,
  because state changes only set a dirty flag instead of calling
  `panel.repaint()` directly.
- Story HTML was included in published page summaries, bloating the state
  payload. HTML stays in the service and is fetched by hash on demand.
- Pointing the plugin at a different server now clears the session, snapshots,
  and queue instead of leaving the previous account's data behind. A refused
  read mark also rolls back its optimistic counter.
- Double-click to open: the first click now selects a row and only a second
  click within 400 ms opens it, preventing an accidental single click from
  opening the reading view.

### Changed

- `chmod` removed from declared dependencies; it was no longer needed after
  the credential handling was revised in 0.1.0.
- User-Agent updated to `noctalia-newsblur/0.2.0`.
- 13 unused translation keys removed from `translations/en.json`:
  `article.feed_source`, `article.reading_time`, `error.back`,
  `feed.mark_older_done`, `panel.quick.no_count`, `picker.folder`,
  `status.offline_retry`, `status.queued_reads`, `status.queued_stars`,
  `story.full_text`, `story.open`, `story.read`, `story.saved_badge`.

## [0.1.0] — 2026-12-10

### Added

- Bar widget showing the unread count; hides at zero, shows `!` on session
  expiry. Badge cap: displays `999+` above 999 unread.
- Quick panel: keyboard-first story triage with `j`/`k` navigation, tabs for
  Unread / Focus / Saved, a reading view with one-second dwell-to-read, feed
  picker, and a footer reporting sync status, offline state, queued marks, and
  rate-limit countdowns.
- Auth panel: username/password tab (via `curl`) and a paste-cookie tab.
  Password is written once to a 0600 temp file and deleted immediately; never
  stored.
- Service: the only network layer. One request in flight at a time, rate-limit
  and offline backoff with exponential retry, feed and page snapshots, optimistic
  unread/saved counts, and a persistent read/star queue that survives restarts
  and replays on reconnect.
- Full offline queue: unread and saved marks are queued when offline, persisted
  to `queue.json` (0600), and flushed automatically on reconnect. NewsBlur
  de-duplicates read marks so replaying is safe.
- 429 backoff: pauses the whole plugin (60 s → 2 min → 5 min → up to 15 min)
  with a countdown in the footer.
- Free-account paywall: the plugin shows the three available stories and
  explains the limit rather than showing an empty list.
- Session cookie stored in `session.json` (0600); never published to shell
  state. Signing out deletes it along with all caches and the queue.
- `curl` and `xdg-open` declared as dependencies in `plugin.toml`.
- Thumbnail image (`thumbnail.webp`, 460 × 300).
