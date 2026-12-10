# NewsBlur for Noctalia — MVP Implementation Plan

**Status:** exploratory and deliberately non-final. This is the plan I would build from, not a contract.
**Location:** `newsblur/PLAN.md`. Research and design references below are relative to it (`../docs/...`).
**Target:** Noctalia plugin API **56** (Noctalia 5.6+). Do not adopt API 57–60 features in this plan.
**Read first:** `../docs/auth.md`, `../docs/more-info.md`, `../docs/opencode-findings.md`,
`../docs/kiro-findings.md`, `../docs/hermes-findings.md`, and the design artboards in `../docs/files/`
(`Main.dc.html`, `Full.dc.html`, `Extras.dc.html`, `How.dc.html`).
**Deliverable shape:** one Luau plugin, no QML, no Quickshell, no webview. All UI is `ui.*` trees.
**Hard constraint:** pure Luau plus the plugin API. No external UI runtime, no bundled webview, no QML.
This is not negotiable for community-store review; revisit only if the shell itself adds such an API.

---

## Build order (read this first)

Everything below this section is reference. This is the order to write code in.

**M0 — spike, before any UI.** Eight experiments, budget a day or two: `curl` login → cookie jar, then
`noctalia.http` with that `Cookie` + a real `User-Agent`; `ui.markdown` on 20 real articles; a 100-row list;
a free account (3-story river, `code: 0`, empty page 2); a simulated 429; the focus filter on both the river
and a feed; panel key capture including held-key auto-repeat; `onResume` after sleep. Details and pass criteria are in §14.1. Do not build the
quick panel until experiments 1, 2 and 6 pass.

**M0 login recipe (run this before writing auth):**

```bash
# 1. Login. Verify code == 1 and that newsblur_sessionid lands in the jar.
curl -sS -c /tmp/nb_cookies.txt -X POST \
  -H "User-Agent: noctalia-newsblur-test/0.1 (+https://github.com/<you>/newsblur)" \
  -H "Content-Type: application/x-www-form-urlencoded" \
  -d "username=YOUR_USER&password=YOUR_PASS" \
  https://www.newsblur.com/api/login

# 2. Validate the cookie and capture fixtures. Never commit a real cookie.
curl -sS -b /tmp/nb_cookies.txt \
  -H "User-Agent: noctalia-newsblur-test/0.1 (+https://github.com/<you>/newsblur)" \
  "https://www.newsblur.com/reader/feeds?flat=false" -o /tmp/feeds.json

# 3. Confirm the cookie jar is readable and 0600 after the plugin writes it.
ls -l /tmp/nb_cookies.txt
```

Strip cookies, usernames and private feed titles out of `/tmp/feeds.json` before saving it under
`tools/fixtures/`. Use a throwaway account for anything that writes.

**M1 — v0.1, six vertical slices.** Each slice ends with something runnable, not a half-built layer.

| Slice | Work | Files (v0.1 set) | Acceptance | Size |
|---|---|---|---|---|
| 0 | Manifest, skeleton, lint, translations | `plugin.toml`, `translations/en.json` | `noctalia plugins lint` clean; `luau --check` clean | S |
| 1 | Auth, session, HTTP, feeds, widget | `service.luau`, `lib/{http,auth,session,api,feeds}.luau`, `widget.luau` | Sign in; badge shows `ps + nt`; restart keeps session | M |
| 2 | Page, story, Markdown, read | `lib/{stories,html,queue}.luau`, `quick.luau` | Unread list; open reads; `m` marks; counts update | L |
| 3 | Save, offline, queue replay | `lib/cache.luau`, `lib/ui/*` | Save works; offline marks survive restart and flush | M |
| 4 | Feed picker, settings, status | `quick.luau` picker view | `f` filters; `ctrl+r` syncs; footer tells the truth | M |
| 5 | Free mode, errors, polish | service + `lib/ui/states.luau` | Free account explains; 401/429/offline handled | M |

That is nine service-side modules, the `lib/ui/` set as each slice needs it, and four entries
(`service`, `widget`, `quick`, `auth`). Split a module when it passes ~300 lines or when two concerns stop
fitting; the fuller module list in §5.4 is the end state, not the starting point.

---

## 0. The plan in one page

Build a **two-speed reader**:

1. **Glance** — the bar widget shows unread (`ps + nt`). Click it; the quick panel opens.
2. **Triage** — the quick panel is a small, attached, keyboard-first list. `j/k` moves, `Enter` or `o`
   opens the story, `m` toggles read, `s` saves, `f` opens a feed picker. Inside the reading view, `o`
   opens the original in the browser (the design's mapping).
3. **Read (v0.2)** — `r` promotes the current story to the reader panel: list on the left, article on the
   right. `t` fetches NewsBlur's extracted full text when the feed excerpt is thin.
4. **Keep** — save/un-save, cached last page, queued read marks, and a visible "3 marks waiting" status.

Hard decisions in this draft:

| Decision | Default |
|---|---|
| Network ownership | One `service.luau`; panels never call `noctalia.http` |
| Auth | Username/password via `curl` to capture the cookie, plus paste-a-cookie fallback; OAuth later |
| Session storage | `newsblur_sessionid` in `pluginDataDir()/session.json`, `0600`; password never stored |
| Offline | Snapshot cache + persistent read/star queue, not a full offline article library |
| Images | Out of MVP; HTML images become alt text or links |
| Training / adding feeds / sharing | Out of MVP |
| Scope shape | v0.1 = widget + quick panel, matching the design's M1. Reader panel, launcher, notifications and full text are v0.2 (M2) |
| Reader panel | **v0.2.** 880 × 620, `ui.markdown`; gated on the M0 article test, not on schedule |
| Free accounts | Detect premium, explain the 3-story river limit, and fall back to one feed at a time |
| Rate limits | One in-flight request, token buckets, conservative backoff, no 429 storms |
| Notifications | Off by default; implemented after the reading loop is stable |
| Visual language | Noctalia palette roles, not the mock's fixed purple; same tree in dark and light |
| Attribution | Visible "Data from NewsBlur" in the panel footer and README |

**MVP cut line if time gets tight:** drop the launcher, shortcut, notifications and full-text extraction from
v0.2. Keep auth, feeds, unread list, read/save, feed picker, badge, snapshot cache, and the read queue. That is
still a useful plugin and it proves the hard parts. The reader panel is already v0.2, so it is not a v0.1 cut.

---

## 1. What the research and design already decide

### 1.1 The inputs, in one table

| Source | What it contributes |
|---|---|
| `../docs/auth.md` | Cookie login is the default; paste-cookie is the fallback; OAuth later; one `auth.luau` module hides the choice |
| `../docs/more-info.md` | Attribution requirement; free-account decision; MVP exclusions; self-hosted server from day one; test login before UI |
| `../docs/opencode-findings.md` | Authoritative response shapes, rate limits, `story_hash`, `has_more` trap, free-river `code: 0`, read/star endpoints |
| `../docs/kiro-findings.md` | Second opinion; some stale details. Do not use it over `opencode-findings.md` |
| `../docs/hermes-findings.md` | Earlier, shallower pass; contains stale OAuth/folder claims |
| `../docs/files/How.dc.html` | `service.luau` is the only network code; two panels share one UI module; sync loop; read queue; failure rules; build order |
| `../docs/files/Main.dc.html` | Quick panel list, reading state, sign-in state, feed picker state |
| `../docs/files/Full.dc.html` | Reader panel: list + preview, 880 × 620, keyboard legend |
| `../docs/files/Extras.dc.html` | Notifications, native right-click menu, launcher, control-center tile, settings; badge counts |
| `../docs/files/brand-*` | Visual reference only; the plugin must use the user's Noctalia palette |

### 1.2 Design review: what I would keep, and what I would change

| Design element | Verdict | Why |
|---|---|---|
| Widget count = `ps + nt` | **Keep** | Correct unread total; `ng` is hidden and must not inflate the badge |
| `service.luau` owns all network code | **Keep** | Single place for cookie, User-Agent, rate limits, cache, and retries. This is the strongest architectural decision in the design |
| Two panels, one UI module | **Keep** | Quick panel for triage; reader panel for long form. Shared rows, tabs, empty states, and key handling |
| `j/k` story, `J/K` feed, `m`, `s`, `o`, `t`, `r` | **Keep, exact mapping** | `o` opens the story in the list and the browser in the reading view, as the artboard legends show. `Enter` is an alias for opening because it is the one key every user tries |
| Feed picker instead of a sidebar | **Keep** | A sidebar in a pop-up panel is a waste of pixels; `f` plus the `/nb` launcher is faster |
| Sync every 5 minutes | **Keep, with a floor** | `/reader/refresh_feeds` allows 30/min but the docs ask for ≤1/min. Default 5 min; never below 60 s |
| Read queue: 5 stories or 10 s | **Keep** | The API is idempotent for read hashes; batching is explicitly recommended |
| Mark read on open | **Keep, but define "open"** | Mark when the reading view is opened and held for ~1 s, not when `j/k` merely moves the highlight. Otherwise flying through a list marks everything read |
| Offline cache in `How.dc.html` | **Adjust** | Ship a *snapshot* of feeds + last page + queued actions, not a full offline article library. Images and old articles are out |
| Free account: one feed at a time | **Keep** | The river returns 3 stories on page 1 and an empty page 2 with `code: 0`; the UI must explain that, not pretend it is "no more stories" |
| No images, training, sharing, adding feeds | **Keep for MVP** | All are separate product surfaces; each would delay the reading loop |
| OAuth later | **Keep** | Cookie login works on every plan; OAuth app registration needs Premium Pro |
| Self-hosted server setting from day one | **Keep** | Cheap to add now; require HTTPS |
| Visible NewsBlur credit | **Add** | API/terms requirement; put it in the panel footer and README |
| Right-click native menu | **Phase** | Nice, but not needed for the core loop. Use a small action row/menu in M2 |
| Notifications off until enabled | **Keep** | Off by default; implement after sync is stable |
| "Same code, dark and light" | **Keep, differently** | Use `on_surface`, `surface_container`, `primary`, `outline`, etc.; never hard-code the mock's `#c9b1f5` |
| Auth inside the quick panel | **Change** | Split auth into its own panel with `dismiss_on_outside_click = false`. A stray click should not discard a password. The quick panel keeps a one-button "Sign in" state |
| Focus count "14" | **Flag** | `/reader/feeds` returns no focus count. `read_filter=focus` is a documented value, but whether the river honours it exactly like `/reader/feed/:id` is an M0 check. Show `Focus` without a number until the first focus page loads; then cache the count 5 min |
| QML / Vue language in the older plan | **Reject** | Community rules require pure Luau + the Noctalia plugin API; no QML, no Quickshell, no external UI runtime |

### 1.3 The three ideas I would protect

1. **One network owner.** If panels fetch, you get three cookie copies, three caches, and three rate-limit
   buckets. Keep the service as the only place that knows the server exists.
2. **The reading ladder.** Glance → triage → read → keep. Each step has one surface and one key. Do not
   turn the quick panel into a full app.
3. **Honest chrome.** "Offline · showing cache", "3 read marks waiting", "Rate limited · retrying in 4m",
   "Free account · All stories needs Premium". A reader that lies about its state is worse than a slow one.

### 1.4 Traceability: design → plan → milestone → file

Every artboard requirement must land somewhere. If a row has no file, it is decorative, not planned.

| Artboard requirement | Plan section | Milestone | Owner (v0.1 unless noted) |
|---|---|---|---|
| Widget count = `ps + nt`; empty at 0; `999+` | §10.9, §11.5 | M1 slice 1 | `widget.luau`, `lib/feeds.luau` |
| Click widget → quick panel; right-click → reader | §11.5, §11.3 | M1 / M2 | `widget.luau` |
| Quick panel list, `j/k`, `Enter`/`o`, `m`, `s`, `f` | §11.2, §12.1 | M1 slice 2 | `quick.luau`, `lib/ui/story_row.luau` |
| Reading view inside the quick panel, `h` back | §11.2 | M1 slice 2 | `quick.luau`, `lib/ui/article.luau` |
| Sign-in state + feed picker state in the panel | §11.2, §11.4, §11.6 | M1 slices 1, 4 | `auth.luau`, `lib/ui/picker.luau` |
| "Long reads move to the reader panel with one key" | §11.3, §12.2 | M2 | `reader.luau` |
| Reader panel 880 × 620, list + preview, no sidebar | §11.3 | M2 | `reader.luau` |
| Same tree in dark and light, palette roles only | §11.1 | M1 | `lib/ui/theme.luau` |
| Unread / Focus / Saved tabs with counts | §10.4, §10.9, §11.2 | M1 | `lib/ui/tabs.luau` |
| Feed picker replaces a sidebar; `f` | §11.6 | M1 slice 4 | `lib/ui/picker.luau` |
| Notifications, native menu, launcher, control-center tile | §3.2, §11.6, §11.7 | M2 | `launcher.luau`, `shortcut.luau`, service |
| Settings page: sync interval, badge, read-on-open, alerts | §11.8 | M1 slice 4 | `plugin.toml` |
| Every action has a key, rows are clickable | §11.10, §12 | M1 | all panels |
| Visible NewsBlur credit | §3.1, §11.2 | M1 | footer, `README.md` |

---

## 2. Product thesis

NewsBlur is a river of stories. Noctalia is a keyboard. The plugin should feel like a command palette for
reading, not like a website in a pop-up.

**Principles**

- **Keyboard first, mouse optional.** Every action has a key; every row is also clickable.
- **No sidebar.** A feed tree belongs in a picker and a launcher, not in a 460 px panel.
- **One service, many surfaces.** The widget, panels, launcher, and shortcut are presentation clients.
- **Queue first, sync later.** A read mark is a local fact until the network agrees.
- **Small state, small pages.** Publish summaries, not article bodies. Fetch content on demand.
- **Free-tier dignity.** Explain the limit; never show a dead end.
- **Crash-only design.** Kill the process at any point; on restart the queue flushes and the cache loads.
- **Native, not a webview.** `ui.markdown`, palette colors, Noctalia controls.
- **Be a good API citizen.** Real User-Agent, one request at a time, backoff, no hammering.

---

## 3. Scope

### 3.1 MVP (v0.1) — the useful core

| Capability | Included | Notes |
|---|---|---|
| Password sign-in | Yes | `curl` + cookie jar; password never stored |
| Paste-cookie sign-in | Yes | Fallback for Google/Apple accounts or no `curl` |
| Dedicated auth panel | Yes | 420 px, `dismiss_on_outside_click = false`; a stray click must not discard a password |
| Session persistence / sign-out | Yes | `session.json` 0600; sign-out clears cache and queue |
| Feed + folder list | Yes | Normalize nested `folders` JSON; counts `ps + nt` |
| Premium / free detection | Yes | `/profile/is_premium`; handle river paywall |
| Unread list | Yes | River for premium; feed-by-feed for free |
| Focus list | Yes | `read_filter=focus` is documented; verify the river honours it in M0 (§10.4) |
| Saved list | Yes | `/reader/starred_stories`; counts from `/reader/starred_counts` |
| Open / read a story | Yes | `story_content` HTML → Markdown |
| Mark read / unread | Yes | Optimistic, queued, idempotent; unread age limits handled (§10.5) |
| Save / un-save | Yes | One hash per call in v0.1 (the endpoint accepts more; batch later) |
| Open in browser | Yes | `xdg-open` with an `https?://` check |
| Bar widget | Yes | Unread count, status tooltip, click opens quick panel |
| Quick panel | Yes | List, reading, feed picker, sign-in CTA, error/offline states |
| Feed picker | Yes | `f`; local fuzzy filter; no network |
| Settings | Yes | Native plugin settings; no custom settings panel |
| Snapshot cache | Yes | Feeds + last page summaries; read-only offline |
| Read/star queue | Yes | Survives restart; flushes on reconnect/resume |
| Rate-limit backoff | Yes | No `Retry-After` available, so conservative exponential backoff |
| Attribution | Yes | Footer + README |

### 3.2 MVP+ (v0.2) — the design as drawn

| Capability | Notes |
|---|---|
| Reader panel | 880 × 620, list + article, `r` from quick panel |
| Full-text extraction | `t` → `/rss_feeds/original_text`; cached; quota-aware |
| Launcher provider | `/nb` fuzzy feed/folder search |
| Control-center shortcut | Unread tile / sync-now tile |
| Notifications | Off by default; spec in §11.11 (trigger, dedupe, cooldown, action) |
| Native context menu | Mark older, save, copy link, open browser |
| Mark feed older as read | Confirm; optimistic; server call |
| Offline polish | Stale badges, queued-count status, retry countdown |
| Free-mode polish | "All" explanation, default to first unread feed, feed-by-feed focus |

### 3.3 Explicitly out of MVP

- Article images, thumbnails, and image caching.
- Training UI (like/dislike, focus/hidden) and prompt classifiers.
- Adding, removing, renaming, or moving feeds/folders.
- Sharing, blurblogs, social feeds, replies, comments.
- Tags, notes, highlights, starred tags.
- OPML import/export.
- Search (`query=`), date filters, dashboards, trending/clusters.
- OAuth app registration and the MCP server.
- Multiple accounts.
- Full offline article archive and offline images.
- Custom themes, custom fonts, animations.
- Any QML, Quickshell, webview, or external UI process.

### 3.4 Definition of done

- Sign in with a password and with a pasted cookie; both survive a Noctalia restart.
- Sign out removes `session.json`, `feeds.json`, `pages.json`, `articles.json`, `queue.json`, and `meta.json`.
- Unread badge equals `sum(ps + nt)` within one refresh of the server.
- Quick panel lists unread/focus/saved; `j/k`, `Enter`, `m`, `s`, `o`, `f` work without a mouse.
- A read mark made offline survives a plugin restart and flushes on reconnect.
- A 429 produces a visible countdown and a retry, not a request storm.
- A free account can read one feed at a time and sees a clear explanation of the river limit.
- 20 real articles render through `ui.markdown` without broken markup or raw HTML.
- A signed-out session (a 200 response with `authenticated: false`) is treated as expired, never rendered.
- `noctalia plugins lint` reports 0 errors; every `.luau` file passes `luau --check` (or `luau-analyze`).
  Do **not** use `lua5.4 loadfile`; it cannot parse Luau syntax.
- Mock harness passes; live smoke passes on a test account.
- README, `thumbnail.webp`, `translations/en.json`, and the NewsBlur credit are present.
- No password, cookie, or token appears in logs, cache files, config exports, or published state.

### 3.5 Cut line

If the schedule slips, cut in this order:

1. Notifications.
2. Shortcut.
3. Launcher.
4. Full-text extraction.
5. Mark-feed-older.

The reader panel is already v0.2, so it is not a v0.1 cut. Never cut: auth validation, read queue,
rate-limit backoff, free-account handling, sign-out cleanup, attribution.

---

## 4. User stories

1. **Glance.** As a user with 128 unread stories, I see `128` on the bar and know it is news, not tasks.
2. **Triage.** I open the quick panel, press `j` three times, press `m` on two stories, and `s` on one, without
   leaving the keyboard.
3. **Read.** I press `Enter` (or `o`) on a story, read it in the quick panel, press `t` for the full text
   (v0.2), and `o` to open the original in Firefox.
4. **Promote (v0.2).** I press `r` to move the same story into the reader panel, which keeps the list visible
   while I read the article.
5. **Keep.** I press `s`; the story appears in Saved. I press `s` again; it disappears.
6. **Find (v0.2).** I type `/nb pho` in the launcher and open Phoronix; the quick panel opens already filtered.
7. **Offline.** I mark four stories read on a train. The footer says `4 marks waiting`. At home, the queue
   flushes and the count reconciles.
8. **Expired session.** My cookie stops working. The widget shows `!`, the panel shows a sign-in card, and my
   unsent marks are still there. After signing in, they flush.
9. **Free account.** I see "All stories needs Premium" and a feed picker; I can still read every individual feed.
10. **Cautious user.** I sign out and verify that no session, cache, or queue files remain.

---

## 5. Architecture

### 5.1 Options considered

| Option | Shape | Verdict |
|---|---|---|
| **A. Service-owned** | One service owns HTTP, auth, cache, queue; entries read `noctalia.state` and send commands | **Chosen.** Matches the design, avoids duplicated credentials, centralizes rate limits, survives panel reloads |
| B. Panel-owned | Each panel fetches and caches | Rejected: three cookie copies, three rate-limit buckets, inconsistent counts, no shared queue |
| C. External CLI | Shell out to `newsblur-cli` and parse JSON | Rejected: extra dependency, no UI state, no offline queue, review burden |
| D. Webview/QML | Embed a browser or QML view | Rejected by community rules; also heavy and non-native |
| E. OAuth-first | Register an OAuth app and use bearer tokens | Deferred: requires Premium Pro to register; cookie login works on every plan |

### 5.2 Chosen shape

```
                    https://www.newsblur.com
                              │
                    ┌─────────▼──────────┐
                    │   service.luau     │  only network code
                    │ auth · http · sync │  only cookie holder
                    │ cache · queue      │  only rate-limit owner
                    └─────────┬──────────┘
                              │ noctalia.state
          ┌───────────────────┼───────────────────┐
          │                   │                   │
   ┌──────▼──────┐    ┌───────▼───────┐   ┌───────▼───────┐
   │ widget.luau │    │  quick.luau   │   │  reader.luau  │
   │ badge/pulse │    │  triage       │   │  long form    │
   └─────────────┘    └───────┬───────┘   └───────┬───────┘
                              │                   │
                       ┌──────▼──────┐     ┌──────▼──────┐
                       │ auth.luau   │     │ launcher    │
                       │ sign-in     │     │ /nb         │
                       └─────────────┘     └─────────────┘
```

### 5.3 Entries

| Entry | Kind | Manifest highlights | Role |
|---|---|---|---|
| `core` | `[[service]]` | `entry = "service.luau"` | Auth, HTTP, sync, cache, queue, state publication, notifications |
| `button` | `[[widget]]` | `entry = "widget.luau"` | Unread badge, status tooltip, click opens quick panel, right-click opens reader |
| `quick` | `[[panel]]` | 460 × content, max 640, attached, `keyboard_focus = "exclusive"`, `capture_keys` | Triage list, reading view, feed picker, sign-in CTA |
| `auth` | `[[panel]]` | 420 × content, max 480, floating, centered, `dismiss_on_outside_click = false` | Password or cookie sign-in (keeps a stray click from discarding a password) |
| `reader` | `[[panel]]` | 880 × 620, floating, centered, `keyboard_focus = "exclusive"`, `capture_keys` | **v0.2** — list + article, full text, save, browser |
| `feeds` | `[[launcher_provider]]` | `prefix = "nb"`, `glyph = "rss"`, `debounce_ms = 200` | **v0.2** — fuzzy feed/folder picker |
| `tile` | `[[shortcut]]` | `entry = "shortcut.luau"` | **v0.2** — control-center tile: unread count / open panel / sync |
| — | `[[panel]] settings` | Not built | Use native plugin settings; no custom settings panel |

v0.1 ships four entries: `core`, `button`, `quick`, `auth`. The reader, launcher and shortcut wait for v0.2,
which keeps the panel count (and the protocol surface) small while the reading loop is proven.

### 5.4 Modules

Start with the v0.1 rows. Add a v0.2 row only when the milestone that needs it starts, and split any file
that passes ~300 lines or stops having one reason to change. This table is the end state, not a build order.

| Module | Responsibility | Stage |
|---|---|---|
| `lib/http.luau` | Wraps `noctalia.http`: headers, Cookie, User-Agent, URL encoding, JSON decode, status classification, `authenticated` guard | v0.1 |
| `lib/auth.luau` | Login modes, `curl` invocation, cookie-jar parsing, session validation, headers, logout | v0.1 |
| `lib/session.luau` | Load/save/delete `session.json`; schema; 0600; never publishes the cookie | v0.1 |
| `lib/api.luau` | Endpoint builders: feeds, refresh, feed/river/starred pages, read/unread/star, mark-feed, original text | v0.1 |
| `lib/feeds.luau` | Normalize `feeds`, nested `folders`, folder paths, counts, premium, order | v0.1 |
| `lib/stories.luau` | Fetch/merge pages, `has_more` loop, dedupe, read overlay, free-river detection | v0.1 |
| `lib/queue.luau` | Persistent read/star intents, coalescing, batching, retry state | v0.1 |
| `lib/cache.luau` | Atomic JSON snapshots, TTL/LRU, schema version, size caps | v0.1 |
| `lib/html.luau` | HTML → safe Markdown; entities; links; code; lists; strip scripts/iframes/images | v0.1 |
| `lib/time.luau` | Relative time from `story_timestamp`; never parse localized date strings | v0.1 |
| `lib/ui/theme.luau` | Palette roles, spacing, radius, type scale; no hard-coded brand colors | v0.1 |
| `lib/ui/tabs.luau` | Unread / Focus / Saved tabs; counts; `1/2/3` | v0.1 |
| `lib/ui/story_row.luau` | Two-line row: title, feed · time, unread dot, saved glyph, focus marker | v0.1 |
| `lib/ui/article.luau` | Article header/meta/body/action row; `ui.markdown` + `ui.scroll` | v0.1 |
| `lib/ui/picker.luau` | Feed/folder filter input + result rows | v0.1 |
| `lib/ui/signin.luau` | Auth panel form (password / cookie tabs) | v0.1 |
| `lib/ui/states.luau` | Loading, empty, zero-subscriptions, offline, rate-limited, paywall, error cards | v0.1 |
| `lib/ui/footer.luau` | Key hints and status line | v0.1 |
| `lib/ratelimit.luau` | Token buckets, priority, 429 backoff, global pause, status (inline in the service until M2) | v0.2 |
| `lib/protocol.luau` | Command id/dedupe helper, watchdog, service-restart recovery (only when a second sender exists) | v0.2 |
| `lib/snapshot.luau` | Build the published summaries; keep payloads small (inline until payloads grow) | v0.2 |

### 5.5 Request lifecycle

1. A panel sends `{ sender, id, op, args }` on `nb.cmd` (`id` is a fresh monotonic number).
2. The service validates the command, applies local optimistic state if appropriate, and enqueues a job.
3. The scheduler waits for the endpoint bucket; at most one request is in flight.
4. `http.luau` adds `Cookie`, `User-Agent`, `Accept`, and sends via `noctalia.http`.
5. The response is classified (`ok`, `auth`, `rate_limit`, `network`, `server`, `api`, `not_found`) and every
   protected response is checked for `authenticated == true`.
6. The service mutates cache/queue/meta, publishes `nb.meta` / `nb.feeds` / `nb.page.*` / `nb.article.*`.
7. The service writes `{ sender, id, ok, error }` to `nb.evt`.
8. The panel marks itself dirty; its `update()` renders once, not once per key.

---

## 6. State and command protocol

### 6.1 State keys

| Key | Publisher | Contents | Stage |
|---|---|---|---|
| `nb.meta` | Service | Auth state (`signed_out` / `signing_in` / `signed_in` / `expired`), username, premium, counts, sync status, queue depth, retry time, version | v0.1 |
| `nb.feeds` | Service | Normalized feeds, folders, order, starred count, fetchedAt | v0.1 |
| `nb.page.quick` | Service | Current quick-panel page: stories, page, hasMore, loading, error, paywall | v0.1 |
| `nb.article.quick` | Service | Open article for the quick panel: markdown, source, error | v0.1 |
| `nb.cmd` | Panels | One command envelope: `{ sender, id, op, args }` | v0.1 |
| `nb.evt` | Service | Reply envelope: `{ sender, id, ok, error }` | v0.1 |
| `nb.open.quick` | Quick | `true` while open; lets the launcher avoid toggling a closed panel | v0.1 (consumed by the v0.2 launcher) |
| `nb.nav` | Launcher | Pending navigation: `{ kind, id, hash }` | v0.2 |
| `nb.page.reader` | Service | Reader-panel page (separate so the two panels never collide) | v0.2 |
| `nb.article.reader` | Service | Open article for the reader panel | v0.2 |
| `nb.open.reader` | Reader | `true` while open | v0.2 |
| `nb.diag` | Service | Debug builds only: last request, last status, no secrets | v0.2 |

Seven keys in v0.1, and the command/reply keys that used to be duplicated per sender are now one `nb.cmd`
and one `nb.evt` carrying `sender`. Add a per-sender key only if the single channel is observed
clobbering an in-flight command. Do **not** publish the cookie, password, full HTTP bodies, or feed
addresses that are not needed for display.

### 6.2 Payload shapes

```lua
-- nb.meta
{
  schema = 1,
  version = "0.1.0",
  server = "https://www.newsblur.com",
  username = "alice",          -- display only
  auth = "signed_in",          -- signed_out | signing_in | signed_in | expired
  premium = true,              -- nil when unknown
  paywall = false,             -- free river detected
  counts = { unread = 128, focus = 14, saved = 812 },
  status = "idle",             -- idle | syncing | offline | rate_limited | error
  message = nil,
  retryAt = 0,
  syncedAt = 0,
  lastAttemptAt = 0,
  offline = false,
  queue = { reads = 0, stars = 0 },
}

-- nb.feeds
{
  schema = 1,
  fetchedAt = 0,
  starredCount = 812,
  order = { 12, 34, 56 },
  feeds = {
    [12] = {
      id = 12, title = "Phoronix", address = "https://...",
      ps = 20, nt = 11, ng = 4, unread = 31,
      active = true, folderPath = { "Tech" },
      updatedSeconds = 180, lastStorySeconds = 300,
      faviconColor = "188ab8",
    },
  },
  folders = {
    { id = "Tech", title = "Tech", path = { "Tech" }, depth = 0, feedIds = { 12, 34 }, unread = 45 },
    { id = "Tech/AI", title = "AI", path = { "Tech", "AI" }, depth = 1, feedIds = { 56 }, unread = 8 },
  },
}

-- nb.page.quick
{
  schema = 1,
  key = "unread:all:1:30",
  kind = "unread",             -- unread | focus | saved | feed | folder
  title = "Unread",
  feedId = nil,
  folderId = nil,
  page = 1,
  stories = {
    {
      hash = "12:126643",
      title = "Wayland compositor adds fractional scaling",
      feedId = 12, feedTitle = "Phoronix",
      authors = "Michael Larabel",
      timestamp = 1796868000,  -- number, from story_timestamp string
      relative = "20m",
      read = false, starred = false,
      score = 1,               -- intelligence aggregate
      tags = { "wayland" },
      url = "https://...",
    },
  },
  hasMore = true,
  loading = false,
  error = nil,
  paywall = false,
  fetchedAt = 0,
}

-- nb.article.quick
{
  schema = 1,
  hash = "12:126643",
  title = "...",
  feedTitle = "Phoronix",
  authors = "Michael Larabel",
  publishedAt = 1796868000,
  markdown = "## ...\n\n...",
  source = "feed",             -- feed | original
  url = "https://...",
  loading = false,
  error = nil,
}
```

### 6.3 Command table

| Op | Sender | Args | Service effect |
|---|---|---|---|
| `auth.password` | auth | `username`, `password` | `curl` login, validate, save session, publish auth, sync |
| `auth.cookie` | auth | `cookie` | Validate cookie with `/reader/feeds`, save, publish |
| `auth.logout` | auth/quick | — | `POST /api/logout` best effort; delete session/cache/queue |
| `sync.feeds` | any | `force` | `GET /reader/feeds`; if `authenticated == false`, publish `expired` and stop; else normalize, publish, save |
| `sync.refresh` | any | — | `GET /reader/refresh_feeds`; merge counts; notify if enabled |
| `page.load` | quick/reader | `kind`, `feedId`, `folderId`, `page`, `append`, `limit` | Cache-first page load; network if stale |
| `page.more` | quick/reader | `key` | Next page; append; dedupe |
| `story.load` | quick/reader | `hash`, `preview` | Publish article markdown; no read mark |
| `story.original` | quick/reader | `hash` | `GET /rss_feeds/original_text`; cache; publish article |
| `story.read` | quick/reader | `hash`, `score`, `feedId` | Queue read; optimistic count; publish |
| `story.unread` | quick/reader | `hash`, `score`, `feedId` | Queue unread; optimistic count; publish |
| `story.save` | quick/reader | `hash` | Queue star; saved count +1 |
| `story.unsave` | quick/reader | `hash` | Queue unstar; saved count −1 |
| `feed.markOlder` | reader/quick | `feedId`, `cutoff` | Confirm; `POST /reader/mark_feed_as_read`; refresh feed |
| `queue.flush` | any | — | Force a flush of pending intents |
| `diag.ping` | any | — | Return status/queue depth; no network |

Priority order for the scheduler: `auth` → `queue.flush` → `page.load` → `sync.feeds` → `sync.refresh` →
`story.original` → focus-count refresh.

### 6.4 Sequence and restart behavior

- One outstanding command per sender, tracked in the service's memory (not on disk). `sender` is one of
  `quick`, `auth`, `reader`, `launcher`.
- **Make each command payload new.** `state.set` may not re-notify for an equal value, so every envelope
  carries a fresh `id` (a monotonic millisecond value). Re-sending the same `{ op, args }` twice must still
  produce two commands; without a fresh `id`, pressing `m` twice quickly on the same story can be dropped.
- The service keeps the last accepted `id` per sender and ignores an `id` it has already seen. No separate
  high-water key is needed: a reloaded panel starts above the service's last value because `id` is wall-clock
  derived.
- A watchdog (30 s) abandons a command whose reply never arrives. If the service restarts, clients retry the
  visible action once; the cache and queue are already on disk.
- Replies echo `{ sender, id }`; a reply with an `id` older than the sender's latest is ignored, so a slow
  reply cannot clobber a newer command.
- Service replies are small; pages and articles are published separately, so an ack does not duplicate content.
- Panels coalesce renders: `watch` sets `dirty = true`; `update()` (every 50 ms) renders once when dirty.
- If a second panel makes the single `nb.cmd` channel lose commands in practice, split it per sender — but
  measure first. Do not build the split on speculation.

### 6.5 Optimistic updates

- Read: decrement the right bucket (`score > 0` → `ps`, `score < 0` → `ng`, else `nt`), clamp at 0; keep the
  row in the current page with a dimmed style. A refresh reconciles.
- Unread: increment the bucket if known; otherwise request a feed refresh and show the row as unread.
- Unread refused because the story is too old (free 15 days / premium 30 days, `code: -1`): roll the count
  back, drop the intent, and show "Too old to mark unread" once. Never fail silently.
- Save: `saved ± 1` immediately; a hard failure rolls back and shows a status line.
- The queue is the source of truth for retries; the UI never waits for the network to update.

---

## 7. Data and storage

### 7.1 Normalized models

- **Feed:** id, title, address, `ps`/`nt`/`ng`, `unread = ps + nt`, active, folder path, updated seconds.
- **Folder:** stable path id (`"Tech/AI"`), title, depth, feed ids (including descendants), aggregate unread.
- **Story summary:** hash, title, feed, authors, timestamp, relative, read, starred, score, tags, URL. No HTML.
- **Article:** hash, title, feed, markdown, source (`feed` / `original`), URL, fetchedAt.
- **Intent:** hash, op (`read` / `unread` / `star` / `unstar`), feedId, score, at, attempts, nextAt.

### 7.2 Files

| File | Contents | Permissions | Retention |
|---|---|---|---|
| `session.json` | Schema, server, username, cookie, userId, savedAt | 0600 | Until sign-out/expiry |
| `feeds.json` | Normalized feeds/folders, premium, starred count | 0600 | 24 h stale-while-revalidate |
| `pages.json` | Last 3 page summaries per view, no HTML | 0600 | 5 min; kept for offline |
| `articles.json` | Last 12–20 rendered Markdown articles | 0600 | 24 h; cap 4 MB |
| `queue.json` | Read/star intents, order, attempts, nextAt | 0600 | Until flushed |
| `meta.json` | Last sync, counts, premium, paywall | 0600 | Indefinite |
| `tmp/` | Login body and cookie jar | 0700 dir, 0600 files | Deleted immediately after login |

- Use `pluginDataDir()`; never store in `pluginDir()`.
- Atomic write: `writeFile(tmp)` → `renameFile(tmp, path)`; `writeFile` creates 0600.
- Cache schema version mismatch: discard that cache, keep the session if its schema matches.
- Size caps: feeds 1 MB, pages 2 MB, articles 4 MB, queue 1 MB/1000 intents.
- On boot, remove orphaned `tmp/*` older than 10 minutes.
- Sign-out deletes every file above except user settings.

### 7.3 Cache policy

- **Feeds:** load from disk at boot and publish immediately; refresh if older than `sync_minutes`.
- **Pages:** stale-while-revalidate. Publish cache, then fetch if older than 60 s or if a refresh found new stories.
- **Articles:** show cached markdown instantly; no network needed to re-read.
- **Original text:** cache 7 days; fetch only on `t`.
- **Invalidation:** a refresh that increases unread invalidates page 1 of unread/focus; a folder/feed change
  invalidates feeds. Never invalidate the queue.

### 7.4 Sign-out

1. Best-effort `POST /api/logout` with the current cookie.
2. Delete `session.json`, `feeds.json`, `pages.json`, `articles.json`, `queue.json`, `meta.json`, `tmp/`.
3. Publish `auth = "signed_out"`, counts zero, empty feeds.
4. Leave plugin settings untouched.

---

## 8. Authentication

### 8.1 Options

| Option | Plan requirement | UX | Security | Verdict |
|---|---|---|---|---|
| Username/password + `curl` | Works on every plan | Type once in the auth panel | Password passes through the plugin; temp files 0600; cookie on disk | **Default** |
| Paste `newsblur_sessionid` | Works on every plan | Copy from browser devtools | No password; cookie still on disk | **Fallback** |
| OAuth 2.0 | App owner needs Premium Pro; users any plan | Browser approval; code paste/helper needed | Token 10 years; no cookie jar; client-secret problem for public plugins | **Later** |

### 8.2 Chosen flow

```
User → auth panel → service
                      │
        password mode │ cookie mode
                      ▼
              curl login / validate cookie
                      │
              code == 1 and authenticated == true
                      │
              session.json (0600, cookie only)
                      │
              GET /reader/feeds → publish → close auth panel
```

1. Auth panel collects username/password or a cookie.
2. Service writes a URL-encoded form body to `pluginDataDir()/tmp/login-<random>.body` (0600).
3. Service runs `curl` with a cookie jar; password never appears in argv.
4. Service parses the JSON response and the cookie jar.
5. Service validates with `GET /reader/feeds`: `authenticated == true` and a `feeds` object.
6. Service saves `session.json`, deletes temp files, publishes `auth = "signed_in"`, and triggers `sync.feeds`.
7. Auth panel closes; quick panel opens.

### 8.3 `curl` mechanics

- Use `noctalia.runAsync(argv, cb)` with an argument array (plugin API 24), not a shell string.
- Args: `curl`, `-sS`, `--max-time`, `30`, `--connect-timeout`, `10`, `-A`, UA, `-H`, `Content-Type:
  application/x-www-form-urlencoded`, `-H`, `Accept: application/json`, `-c`, jar, `-o`, response, `-w`,
  `%{http_code}`, `--data-binary`, `@body`, URL.
- The body file contains `username=<urlencoded>&password=<urlencoded>`.
- Read the response JSON; success is `code == 1`; errors usually live in `errors.__all__`.
- Parse the Netscape cookie jar: accept normal lines and `#HttpOnly_` lines; name is field 6, value field 7.
- Delete body/jar/response even on failure; `onExit` also removes `tmp/`.
- If `curl` is missing (`noctalia.commandExists`), show the cookie-paste tab with a short explanation.
- Log only `status`, `curl exitCode`, and a sanitized error; never the body or cookie.

### 8.4 Session

```lua
-- session.json
{
  schema = 1,
  server = "https://www.newsblur.com",
  username = "alice",
  cookie = "newsblur_sessionid=...", -- or just the value
  userId = 12345,
  savedAt = 1796868000,
}
```

- The cookie is a bearer credential. Keep it in the service VM only; never publish it in `nb.*`.
- `auth.headers()` returns `Cookie: newsblur_sessionid=...`, `User-Agent: ...`, `Accept: application/json`.
- The User-Agent is non-empty, stable, and not `nativehost`: `noctalia-newsblur/<version> (+<repo URL>)`.
- If the UA is banned, show a specific error; do not spoof a browser.

### 8.5 Expiry and sign-out

- Any 401/403 on a protected endpoint → `auth = "expired"`; keep cache and queue. The same applies to a 200
  whose body says `authenticated: false` (§9.2, §13).
- The widget shows `!`; the quick panel shows "Session expired" with a Sign in button.
- After re-auth, flush the queue and refresh feeds.
- Sign-out is explicit; also clear the queue only after warning that unsent marks will be lost, or flush first.
- `/api/logout` is best effort; local deletion always happens.

### 8.6 Self-hosted servers and OAuth seam

- `server` setting from day one; normalize trailing slash; **require `https://`**.
- Cookie domain comes from the configured host; `curl` handles it.
- `allow_insecure_tls` is **not a setting in v0.1**; requests hard-code `false`. A self-hosted server with a
  broken certificate chain is unsupported until a later release. Do not allow plain HTTP.
- `auth.luau` exposes `mode()`, `headers()`, `login()`, `logout()`, `status()`. An OAuth implementation can replace
  the cookie branch without touching sync or panels.
- OAuth later: PKCE S256, public client, manual code paste or a tiny helper; never ship a client secret.

### 8.7 Security checklist

- [ ] Password is never written to settings, logs, cache, state, or notifications.
- [ ] Password is never in a process argument list.
- [ ] Temp files are 0600 and removed on success and failure.
- [ ] Cookie is 0600 and never published to `nb.*`.
- [ ] Sign-out deletes all credentials and cached personal data.
- [ ] Error messages shown to the user are sanitized; full response bodies stay in debug logs only if explicitly enabled.
- [ ] URLs opened externally are `https?://` only.
- [ ] HTML is stripped of scripts, iframes, forms, event handlers, and `javascript:` links before Markdown.
- [ ] `curl` uses an argv array, never shell interpolation.
- [ ] `allow_insecure_tls` is hard-coded `false` (no setting in v0.1) and never enabled by a state payload.

---

## 9. Network, rate limits, and sync

### 9.1 HTTP wrapper

`lib/http.luau` builds requests for `noctalia.http`:

```lua
{
  url = base .. path .. query,
  method = "GET" | "POST",
  body = form_body,             -- "" for GET
  headers = {
    "Cookie: newsblur_sessionid=...",
    "User-Agent: noctalia-newsblur/0.1 (+...)",
    "Accept: application/json",
    "Content-Type: application/x-www-form-urlencoded", -- POST only
  },
  follow_redirects = false,
  allow_insecure_tls = false,
}
```

Important runtime facts:

- `noctalia.http` returns a status and a body (bodies over 64 MiB fail); treat the body as the payload and
  do not assume an `ok` field. **It does not expose response headers**, so `Retry-After` is not available even
  though the server sends it. Backoff must be conservative and local.
- `status = 0` means the transfer never happened (network/proxy/TLS).
- Bodies over 64 MiB fail; a page of stories is far below that.
- There is no cookie jar; send the `Cookie` header manually.
- `follow_redirects = false` avoids leaking the cookie to another host. Use canonical endpoints.
- Never parse `result: "ok"` as success. Check HTTP status and `code`/`message`.

### 9.2 Error taxonomy

| Kind | Detection | UI | Retry? |
|---|---|---|---|
| `auth` | 401/403, except UA-ban body | Sign-in card; widget `!` | Only after re-auth |
| `auth` (silent) | 2xx but `authenticated == false` on a protected endpoint; `0:`-prefixed feed ids on starred stories | Treat exactly like `auth`: sign-in card, keep queue. Never render the dummy data | Only after re-auth |
| `ua` | 403 body contains `User agent banned` | Specific error; no retry | No |
| `rate_limit` | 429 | Countdown; "NewsBlur asked us to slow down" | Exponential, global pause |
| `network` | status 0 | Offline banner; cache | Yes, with backoff |
| `server` | 5xx | Error card; keep cache | Yes, capped |
| `not_found` | 404 (page > 400, unknown story) | Inline message | No |
| `api` | 2xx with `code == -1` | Message from server, sanitized | Sometimes, depending on message |
| `too_old` | `code == -1` on unread with an age message | "Too old to mark unread"; roll back the optimistic count | No |
| `paywall` | River `code == 0` and message | Free-account explanation | No |
| `parse` | JSON decode failure | "Unexpected response" | Once, then cache |

### 9.3 Self-imposed budgets

| Bucket | Server limit | Self-imposed | Notes |
|---|---|---|---|
| `/reader/feeds` | 60/min | 30/min | Boot + manual refresh |
| `/reader/refresh_feeds` | 30/min | 1 per `sync_minutes` (min 1/min) | Docs ask ≤1/min |
| `/reader/starred_stories` | 100/5 min | 20/5 min | Saved tab |
| `/rss_feeds/original_text` | 30/min | 10/min | Only on `t` |
| Story endpoints | 500/5 min per IP | 60/min, burst 20 | Includes feeds, feed, river, starred, read |
| Writes | no strict per-endpoint limit | 30/min | Batched reads |

The per-IP 500/5 min cap is the one that matters in production. A single user browsing quickly can stay under it,
but a bug that fetches on every keypress will not. Coalesce and cache.

### 9.4 Scheduler

- One in-flight request at a time; a priority queue of jobs.
- Each job declares a bucket, priority, `run(cb)`, and retry policy.
- `update()` (1 s) pumps the queue; `enqueue()` also pumps immediately.
- Page loads are debounced/coalesced: only the latest `story.load` or `page.load` for a sender survives.
- `auth` and `queue.flush` jump ahead of `sync.refresh`.
- If a 429 arrives, pause the whole story budget for 60 s, then exponential per bucket.
- Never issue a `refresh_feeds` while a page load is pending.

### 9.5 Polling and resume

- Boot: cached snapshot → `/reader/feeds` (if session) → publish. If that call returns `authenticated: false`,
  publish `expired` and do not use the response's feeds.
- Every `sync_minutes` (default 5, min 1): `/reader/refresh_feeds`.
- Panel open: if the current page is older than 60 s, refresh it once.
- Manual `ctrl+r`: `sync.refresh` + current page refresh, rate-limited.
- `onResume()` (plugin API 48): reset `lastAttempt`, schedule a sync in 2 s, retry on failure; the network may still
  be coming up.
- `onSuspend()`: persist queue/cache; do not rely on network.
- `onConfigChanged()`: if `server` changed, sign out/invalidate; if `sync_minutes` changed, recompute the next due
  time; if `mark_read_on_open`/notifications changed, update local behavior.

### 9.6 Backoff

No `Retry-After`, so use:

```
delay = min(900, 2^attempt) seconds + jitter(0..20%)
```

- 1st 429: 60 s global pause.
- 2nd: 2 min.
- 3rd: 5 min.
- 4th+: up to 15 min.
- Reset attempts after a successful request in that bucket.
- Show a countdown in the footer; do not notify on every failure.
- On `status = 0`, treat as offline: 5 s, 10 s, 30 s, then 2 min; reset on success.

---

## 10. Reading pipeline

### 10.1 Boot

1. Load session, cache, queue, meta.
2. Publish cached `nb.meta`, `nb.feeds`, and the last page for each panel.
3. If no session: `auth = "signed_out"`; stop network.
4. If session: `GET /reader/feeds`; require `authenticated == true` before using any field. A 200 with
   `authenticated: false` is a signed-out state, not empty data.
5. Normalize feeds/folders; compute counts; detect premium. If the feed map is empty **and** `authenticated`
   is true, show the zero-subscriptions state (§11.9), not "all caught up".
6. Publish; save cache; schedule a page load for the open panel.
7. Flush the queue if online.

### 10.2 Page loading and `has_more`

```
page = 1
while true:
  response = GET page endpoint
  if free river and code == 0: paywall = true; stop
  append deduped stories
  if response.has_more == false: stop
  if response.hidden_stories_removed > 0 and stories empty: continue once
  if stories empty and hidden == 0: stop        -- avoid server edge loop
  page += 1
  if page > 400: stop
```

- `has_more` means "this page came back full", not "there is definitely another page".
- A full last page can be followed by one empty page. Tolerate it.
- `page 401` is a 404; cap at 400.
- Dedupe by `story_hash` across appended pages.
- Page size 30; hard cap 50. The server's river default is 12, so pass `limit` explicitly.
- For `/reader/feed/:id`, `limit` is clamped 1–100; non-numeric becomes 6.
- For starred, stop when fewer than `limit` stories arrive (the response may not include `has_more`).
- Keep read rows in the current page with a dimmed style; do not remove them until the tab reloads. This prevents
  selection jumps while triaging.

### 10.3 Free accounts

- Detect via `/profile/is_premium` (`is_premium`, `is_premium_archive`), plus the river `code: 0` signal.
- River page 1 is truncated to 3 stories; page 2+ is empty with `code: 0` and a "premium feature" message.
- Do **not** treat that empty page as "no more stories".
- Default free view: first feed with unread. The All tab shows a clear card:
  "All stories is a Premium feature. Pick a feed to read, or upgrade on NewsBlur."
  with a "Choose feed" button.
- Feed pages, saved stories, and read/save actions should still work; verify saved on a free account in M0.
- Focus may work per feed; if the river focus is paywalled, merge focus pages feed-by-feed.

### 10.4 Focus

- Preferred: `/reader/river_stories?read_filter=focus&limit=30&page=1`. `focus` is a documented
  `read_filter` value, not a guess.
- M0 checks one thing: that the river honours `focus` the same way `/reader/feed/:id` does. If it does not,
  fall back to `/reader/unread_story_hashes?read_filter=focus` for the hash set and fetch stories by hash via
  `/reader/river_stories?h=...` in batches of ≤100. Keep this fallback one branch in `stories.luau`, not a subsystem.
- Count: show `Focus` without a number until the first focus page loads. Then cache `focus = len(first page)`
  for 5 minutes as a floor (`30+` when the page is full), not as an exact total.
- Story `score > 0` is the visible focus marker; `score < 0` is hidden and should not appear.

### 10.5 Read queue

- Intent per hash, coalesced to the last user intent:
  - read then unread → `unread`
  - unread then read → `read`
  - star then unstar → `unstar`
- Flush when 5 read intents accumulate or 10 s pass, whichever first.
- `POST /reader/mark_story_hashes_as_read` with repeated `story_hash` fields; optional `read_times` omitted.
- `POST /reader/mark_story_hash_as_unread` with repeated `story_hash`. The server refuses hashes older than
  15 days (free) or 30 days (premium).
- `POST /reader/mark_story_hash_as_starred` / `unstarred` one hash per call in v0.1 (the endpoints accept
  several; the >1 response shape is a list, so batch later with that in mind).
- Success: `code == 1`; remove intents; update counts.
- 429/network/5xx: keep; set `nextAt`; do not spin.
- 401/403 or `authenticated == false`: keep; set auth expired.
- `code == -1` on a read/unread intent: roll back the optimistic count, drop the intent, and show
  "Too old to mark unread" (or the sanitized server message). Do not retry forever, and do not fail silently.
- Persist after every change; the queue is safe to resend after a crash.
- On restart, load and flush; no user action needed.

### 10.6 Save

- `s` toggles saved.
- Optimistic `saved ± 1`; call endpoint immediately (not batched) so the Saved tab reflects it.
- On transient failure, keep a star intent in the queue; on hard failure, roll back and show a status line.
- Un-save removes the row from the Saved tab after a short delay; keep an inline "Unsaved" state until reload.

### 10.7 Full text

- `t` calls `GET /rss_feeds/original_text?story_hash=...`.
- If `failed == true` or text is short, keep the feed content and show "Full text unavailable".
- Cache the result 7 days; rate-limit 10/min.
- Show a small "Extracted text" badge; `o` still opens the original.
- Do not auto-fetch for every story; it is a user action.

### 10.8 HTML → Markdown

`lib/html.luau` is a small, defensive converter:

- Strip `<script>`, `<style>`, `<iframe>`, `<form>`, `<object>`, `<embed>`, `<svg>`, comments.
- Block tags: `p`, `div`, `br` → blank line; `h1`–`h6` → `#`; `ul/ol/li` → `-`/`1.`; `blockquote` → `>`;
  `pre/code` → fenced blocks; `hr` → `---`.
- Inline: `strong/b` → `**`, `em/i` → `*`, `code` → backticks, `a[href]` → `[text](url)` if `http(s)`,
  otherwise text.
- Images: drop, or use alt text as a bracketed note; no remote image loads.
- Decode common entities (`&amp;`, `&lt;`, `&gt;`, `&quot;`, `&#39;`, `&nbsp;`); leave unknown entities as text.
- Resolve relative links against `story_permalink` / `feed_link`.
- Cap input at 512 KB and output at 256 KB; if conversion yields nothing, strip tags and show plain text.
- Never pass raw HTML to `ui.markdown`.

### 10.9 Counts

- Unread feed = `ps + nt`; never include `ng`.
- Folder = sum of descendant feeds.
- All = sum of all feeds.
- Saved = `/reader/starred_counts` (primary; also returns per-tag counts); fallback to `starred_count` on
  `/reader/feeds`. Do not double-count tags.
- Focus = lazy as described.
- Mark read: decrement the bucket based on `score`; mark unread: increment; clamp at 0; refresh reconciles.
- Signed-out data never counts: if a response carries `authenticated: false` or `0:`-prefixed feed ids
  (the anonymous dummy user), discard it and show the sign-in card.

### 10.10 Mark read on open (dwell rule)

"Open" means the reading view has been visible for the dwell constant (1000 ms, not a setting) with the same
story. The rule:

- `j`/`k` in either panel moves the selection and **resets** the timer. Skimming never marks anything read.
- `Enter`/`o` opens the reading view and starts the timer. Leaving with `h` before it fires does not mark.
- Any story change (tab switch, feed change, reload) clears a pending timer, including a service restart.
- When the timer fires, queue one read intent and dim the row; do not wait for the network.
- If `mark_read_on_open` is off, only `m` marks read; the timer is not armed at all.
- The reader panel (v0.2) uses the same rule; its `j`/`k` preview debounce (200 ms) resets the dwell timer.

---

## 11. UI specification

### 11.1 Visual language

- Use Noctalia palette roles, not fixed colors: `surface`, `surface_container`, `surface_container_high`,
  `on_surface`, `on_surface_variant`, `primary`, `outline`, `error`.
- Radius 12 for panels/cards, 8 for rows; spacing 4/8/12; row height 38–40.
- Type: 20/15/13/11 px; weights `medium`/`bold`; one line for meta, two for titles (`maxLines = 2`).
- Unread: primary dot + `on_surface` title. Read: `on_surface_variant` title, no dot.
- Focus: small `bolt`/`star` glyph in primary; saved: `bookmark-filled`.
- Borders: `outline/0.3`; hover/selected: `surface_container_high`.
- No images, no gradients, no animations beyond the host's own.
- Footer always shows the key hints and the status; the status is not a toast.

### 11.2 Quick panel (460 × content, max 640, attached)

```
┌────────────────────────────────────────────┐
│ NewsBlur            128 unread    ⟳  ⌕  × │
│ ● Unread 128   ○ Focus 14   ○ Saved 812    │
│ ────────────────────────────────────────── │
│ ● Wayland compositor adds fractional…      │
│   Phoronix · 20m                    ★      │
│ ● A tour of Luau type checking             │
│   Lobsters · 41m                           │
│ ○ Why RSS readers are coming back          │
│   The Verge · 1h                           │
│ …                                          │
│ ────────────────────────────────────────── │
│ j/k move  ↵/o open  m read  s save  f feeds│
└────────────────────────────────────────────┘
```

- Header: title, unread pill, sync button, feed-picker button, close button.
- Tabs: Unread / Focus / Saved; clicking is allowed; `1/2/3` switches.
- List: `ui.scroll` with `revealKey = "story:<hash>"`; rows keyed by hash.
- Footer: key hints; right side shows `Offline · cache` or `4 marks waiting` or `Retry 4m`.
- Empty: "You're all caught up." + Sync button.
- Zero subscriptions (authenticated, no feeds): "No feeds yet — add some on newsblur.com" + Open NewsBlur button.
- Loading: 3 skeleton rows; no spinner animation.
- Error: message + Retry.
- Paywall: free-account card + Choose feed.
- Signed out: "Sign in to NewsBlur" + button (opens auth panel).
- Reading view: replaces the list; title, feed/meta, Markdown body, action row; `h` back; `r` reader panel (v0.2);
  `o` opens the browser here.
- Short reads stay in the quick panel; long reads are a deliberate `r`.
- Do not auto-switch to the reader panel; that is jarring.

### 11.3 Reader panel (880 × 620, floating, centered; v0.2)

```
┌──────────────────────────────────────────────────────────────┐
│ NewsBlur   Unread 128  Focus 14  Saved 812      ⟳  o  ×      │
│ ┌────────────────────────┬─────────────────────────────────┐ │
│ │ ● Wayland compositor…  │ Wayland compositor adds         │ │
│ │   Phoronix · 20m       │ fractional scaling              │ │
│ │ ● A tour of Luau…      │ Phoronix · 20m · Michael L.     │ │
│ │   Lobsters · 41m       │ ─────────────────────────────── │ │
│ │ ○ Why RSS readers…     │ Markdown article …              │ │
│ │   The Verge · 1h       │                                 │ │
│ │ …                      │                                 │ │
│ └────────────────────────┴─────────────────────────────────┘ │
│ j/k story  ↵ read  m read  s save  t text  o browser  f feed │  (v0.2)
└──────────────────────────────────────────────────────────────┘
```

- Left list 300 px; right article `flexGrow = 1`; no sidebar.
- Article: title, feed · relative time · authors, tags, Markdown body, action row.
- `ui.scroll` with `revealKey = "article:<hash>"` to reset to the top on story change.
- Preview on selection with a 200 ms debounce; service keeps only the latest request.
- `Enter` focuses the article / marks read after dwell; `space`/`shift+space` scroll.
- `t` full text; badge "Extracted"; `o` browser; `y` copy link.
- If the panel is clamped on a small output, the list shrinks first; the article keeps `flexGrow`.
- Empty/loading/offline/error mirror the quick panel.

### 11.4 Auth panel (420 × content, max 480, floating, centered, no outside dismissal)

- Title: "Sign in to NewsBlur".
- Tabs or two buttons: **Password** and **Paste cookie** (use `ui.button`, not `ui.segmented`, which requires
  plugin API 60).
- Password: username, password (`password = true`), Sign in; `submitOnEnter = true`; `focus = true` on username.
- Cookie: one multiline? No; a single-line secret-ish input plus a "How to find it" hint.
- Error line: server message, sanitized.
- Footer: "The password is used once and never stored. The session cookie is stored on this machine."
- `dismiss_on_outside_click = false`; Escape still closes (host).
- On success: close, publish, open quick panel.

### 11.5 Widget

- Glyph `rss`; text = unread count (empty when 0; `999+` cap).
- Glyph color: `primary` when unread; `error` when auth expired; `on_surface_variant` when 0.
- Tooltip rows:
  - `Unread` / `128`
  - `Focus` / `14` (or `—`)
  - `Saved` / `812`
  - `Status` / `Synced 2m ago` or `Offline` or `Sign in`
- Click toggles the quick panel; right-click toggles the reader panel (v0.2; until then it is a no-op or a
  "reader arrives in v0.2" status); middle click remains the shell's settings.
- Respect `show_badge`; hide text but keep the glyph when off.

### 11.6 Launcher (`/nb`, v0.2)

- Empty query: All stories, Focus, Saved, top 5 feeds by unread.
- Text: fuzzy match over feed title, folder path, and feed address; `noctalia.fuzzyScore`.
- Result: title, subtitle `Folder · 31 unread`, glyph `rss`/`folder`.
- `onActivate`: set `nb.nav`, then open quick if `nb.open.quick` is false; if it is already open, the panel's
  `state.watch("nb.nav")` handles it without toggling closed.
- `debounce_ms = 200`; no network.

### 11.7 Shortcut (v0.2)

- Label: `NewsBlur`; icon `rss`; active when unread > 0.
- Click opens the quick panel.
- Optional alternative: a "Sync now" tile that shows `setActive(true)` while syncing. Pick one; do not ship both.
- Do not use the shortcut for notifications in MVP.

### 11.8 Settings (native manifest)

Five settings in v0.1. Everything else is a constant until someone asks for it.

| Key | Type | Default | Why |
|---|---|---|---|
| `server` | string | `https://www.newsblur.com` | Self-hosted; HTTPS only |
| `sync_minutes` | int | 5 | Min 1, max 60 |
| `mark_read_on_open` | bool | true | Mark after ~1 s in the reading view |
| `show_badge` | bool | true | Widget text on/off |
| `notifications` | bool | false | New-story/focus toast (no effect in v0.1) |

Hard-coded constants, not settings: page size 30 (10–50 clamp), dwell 1000 ms, default tab `unread`,
bulk-read always confirms, `allow_insecure_tls = false`. `notifications=true` does nothing until M2; do not
show a dead toggle that appears to work.
<!-- NOTE (v0.2): notifications are fully implemented in service.luau (§11.11). The paragraph above
     describes the v0.1 state and is kept for historical accuracy; the toggle is live in 0.2.0. -->

No password, cookie, or token in settings. `secret = true` is not a substitute for not storing a password.

### 11.9 State matrix

| State | Surface | Copy/behavior |
|---|---|---|
| Signed out | Quick | "Sign in to NewsBlur" + button; widget `rss` no count |
| Signing in | Auth | Disabled button; "Signing in…" |
| Auth expired | Quick/widget | "Session expired" / `!`; Sign in; queue preserved |
| Loading | Panels | 3 skeleton rows |
| Empty | Panels | "You're all caught up." + Sync |
| Zero subscriptions | Quick | "No feeds yet — add some on newsblur.com" + Open NewsBlur |
| Silent auth failure | Quick/widget | 200 with `authenticated: false`: treat as expired; never show the dummy data |
| Offline | Panels/widget | "Offline · showing cache"; queued count; retry |
| Rate limited | Footer | "Slow down · retry 4m"; no request storm |
| Paywall | Quick | Free-account card + Choose feed |
| Server error | Panels | "NewsBlur returned an error"; Retry |
| Story 404 | Article | "This story is no longer available"; back |
| Full text failed | Article | "Full text unavailable"; keep feed content |
| Cache corrupt | Panels | Rebuild from network; "Cache reset" log only |

### 11.10 Accessibility

- Every action is a real `ui.button` or a clickable container; keyboard focus order follows the visual order.
- `ui.input` gets `focus = true` only on creation; give it a stable key.
- Tooltips on icon-only buttons.
- Do not rely on color alone: unread dot + title weight; saved glyph + label.
- `maxLines = 2` on titles; no clipped mid-word text.
- No motion; respect the shell's reduced-motion posture by not adding any.
- Contrast: use palette roles; never hard-code low-contrast grays.

### 11.11 Notifications (v0.2, off by default)

An unopened reader is not a good pager, so this is deliberately narrow:

- **Source:** the `/reader/refresh_feeds` count diff and the stories it returns. Never poll separately for toasts.
- **Trigger:** only when `notifications = true`, the session is valid, and the poll is not the first after boot,
  sign-in or resume. Fire only for stories whose `score > 0` (Focus), capped at 3 per poll.
- **Dedupe:** keep a `notified` set of `story_hash` in `meta.json`; never notify a hash twice. Prune to the
  last 500 hashes. A story already marked read does not notify.
- **Cooldown:** one toast per 30 minutes (constant, not a setting). If a poll is inside the cooldown, skip
  silently — do not queue it for later.
- **Copy:** "3 new Focus stories" plus feed titles; never the article body.
- **Action:** "Open" sets `nb.nav` to the first notified story and opens the quick panel. A second action,
  "Mark read", is optional in v0.2 and must use the normal read queue.
- **Never notify:** on auth errors, offline, rate limiting, paywall, or when the panel is already open on that
  tab. Notification failure must never block sync.

---

## 12. Keyboard map

### 12.1 Quick panel

| Key | Action |
|---|---|
| `j` / `k` | Next / previous story |
| `J` / `K` | Next / previous feed (in All/feed view) |
| `g` / `G` | First / last story |
| `Enter` | Open the reading view |
| `space` | Open the reading view (same as Enter) |
| `h` | Back to the list |
| `r` | Open the reader panel at the current story (v0.2) |
| `m` | Toggle read / unread |
| `u` | Mark unread |
| `s` | Toggle saved |
| `t` | Fetch full text (reading view) |
| `o` | In the list: open the reading view. In the reading view: open the original in the browser |
| `y` | Copy the story link |
| `f` | Feed picker |
| `1` / `2` / `3` | Unread / Focus / Saved |
| `ctrl+r` | Sync now |
| `?` | Help overlay |

### 12.2 Reader panel (v0.2)

| Key | Action |
|---|---|
| `j` / `k` | Next / previous story; preview after 200 ms |
| `J` / `K` | Next / previous feed |
| `Enter` | Focus the article; mark read after dwell |
| `space` / `shift+space` | Scroll article down / up |
| `m` / `u` | Toggle read / mark unread |
| `s` | Toggle saved |
| `t` | Full text |
| `o` | Browser |
| `y` | Copy link |
| `f` | Feed picker |
| `1` / `2` / `3` | Tabs |
| `ctrl+r` | Sync now |
| `?` | Help |

### 12.3 `capture_keys` and exceptions

Quick:

```toml
capture_keys = [
  "j", "k", "shift+j", "shift+k", "g", "shift+g",
  "Return", "space", "h", "r", "m", "u", "s", "t", "o", "y", "f",
  "1", "2", "3", "ctrl+r", "question"
]
```

Reader:

```toml
capture_keys = [
  "j", "k", "shift+j", "shift+k", "g", "shift+g",
  "Return", "space", "shift+space", "m", "u", "s", "t", "o", "y", "f",
  "1", "2", "3", "ctrl+r", "question"
]
```

- `Escape` is always the host's cancel key; it cannot be captured. Use `h` for "back" inside the panel.
- A focused `ui.input` wins first for printable keys, so typing in the feed picker or auth form does not trigger
  `j/k/m`.
- If `question` is not a valid chord on the installed build, use a "?" help button and drop it from the manifest.
- Do not capture `Tab`, `shift+Tab`, or Super chords; they belong to the host/compositor.
- **Auto-repeat is real.** `onKey(chord, pressed)` keeps firing `pressed = true` while a key is held (observed in
  the installed Basecamp plugin; re-check on the target build). So:
  - `j`/`k`/`g`/`G` are fine to auto-repeat; movement is idempotent and fast scrolling is a feature.
  - `m`, `s`, `u`, `t`, `r`, `o`, `y`, `ctrl+r` must latch: remember `heldChord` and ignore a repeat until
    `pressed = false` arrives. Otherwise holding `s` toggles save on and off.
  - Never bind the same chord to two different actions in one panel.
- Only act on the first `pressed = true` after a `pressed = false`; treat `pressed = false` as "release", not as
  an action trigger. Modal keys (`Return`, `space`) are safe either way.

---

## 13. Failure states

| Situation | Detection | UI | Behavior |
|---|---|---|---|
| No session | `session.json` missing | Sign-in card | No network; widget no count |
| Expired session | 401/403 on protected endpoint | "Session expired"; widget `!` | Keep cache/queue; re-auth then flush |
| Silent auth failure | 2xx with `authenticated: false`, or `0:` feed ids | Same as expired | Discard the payload; no sign-out file change |
| No subscriptions | `authenticated: true`, feeds `{}` | "No feeds yet" | Link to newsblur.com; no retry storm |
| Banned UA | 403 body `User agent banned` | Specific error | Do not retry; tell the user |
| Wrong password | login `code != 1` | Field error | Stay on auth; no session file |
| 429 | HTTP 429 | Countdown | Global pause; exponential; no storm |
| 5xx | HTTP 5xx | Error card | Retry with capped backoff |
| Network down | status 0 | Offline banner | Cache; queue; retry |
| Empty list | `stories = {}` and `has_more = false` | "All caught up" | No error |
| Free river | `code = 0`, 3 stories | Paywall card | Feed-by-feed; no page 2 |
| Page 400 | 404 | "End of list" | Stop |
| Story 404 | `code = -1` / 404 | Inline message | Back |
| Original text failed | `failed = true` | "Full text unavailable" | Keep feed content |
| Malformed JSON | decode error | "Unexpected response" | Retry once; cache |
| Corrupt cache | schema/decode failure | Loading | Discard cache; refetch |
| Service restart | command `id` replays / stale reply | No visible break | Reload cache; retry the visible action once |
| Sleep/resume | `onResume` | "Syncing…" | Retry; network may be slow |
| Sign-out | explicit | Signed-out state | Delete all credentials/cache/queue |
| Plugin update | version change | Silent | Schema migration or cache reset |

---

## 14. Milestones

### 14.1 M0 — Spike (do this before building UI)

| # | Experiment | Pass criteria | Fallback |
|---|---|---|---|
| 1 | `curl` login + native GET | Cookie captured; `/reader/feeds` returns `authenticated: true`; no UA 403 | Cookie paste only |
| 2 | `ui.markdown` on 20 real articles | Headings/lists/code/links look right; no raw HTML; large article scrolls | Strip to plain text; add "Open original" |
| 3 | 100-row list | Render/open/scroll without lag; selection reveal works | Page 30; "load more" |
| 4 | Free account | Confirm 3-story river, `code: 0`, empty page 2; saved behavior | Feed-by-feed only |
| 5 | 429 handling | Simulated 429 pauses and retries; no request storm | Conservative fixed 5-min pause |
| 6 | Panel key capture | `j/k/m/s/Enter/o/space/1/2/3` arrive; inputs win; a held key auto-repeats and the latch fires once | Reduce to arrows + buttons |
| 7 | Focus | River and `/reader/feed/:id` both honour `read_filter=focus`; count is plausible | Hash fallback in `stories.luau` |
| 8 | `onResume` | Service resyncs after sleep | Manual `ctrl+r` |

Also check, without building UI: `authenticated: false` on a signed-out `/reader/feeds` (make sure a 200 with
dummy data is distinguishable), and that the `ui.markdown` test article set includes lists, code and links.
Do not build the quick panel until experiments 1, 2 and 6 pass. The launcher test moves to M2.

### 14.2 M1 — Vertical slices (v0.1)

| Slice | Work | Files | Acceptance | Size |
|---|---|---|---|---|
| 0 | Manifest, skeleton, lint, translations | `plugin.toml`, `translations/en.json`, empty entries | `noctalia plugins lint` clean; `luau --check` clean | S |
| 1 | Auth + session + http + feeds + widget | `service.luau`, `lib/{http,auth,session,api,feeds}.luau`, `widget.luau` | Sign in; badge shows `ps+nt`; restart keeps session; silent-auth 200 rejected | M |
| 2 | Page + story + Markdown + read | `lib/{stories,html,queue}.luau`, `quick.luau`, `lib/ui/*` | Unread list; `Enter`/`o` reads; `m` marks; counts update | L |
| 3 | Save + offline + queue replay | `lib/cache.luau`, service flush | Save works; offline marks survive restart; reconnect flushes | M |
| 4 | Feed picker + settings + status | picker view, manifest settings | `f` filters; `ctrl+r` syncs; footer shows status | M |
| 5 | Free mode + errors + polish | service + `lib/ui/states.luau` | Free account explains; 401/429/offline handled | M |

`lib/protocol.luau`, `lib/snapshot.luau` and `lib/ratelimit.luau` are intentionally absent: v0.1 keeps that
logic inline in the service and adds files in M2 if they earn it.

### 14.3 M2 — Daily driver (v0.2)

- Reader panel (`reader.luau`, shared `lib/ui/article.luau`).
- Full text (`t`), original-text cache.
- Launcher `/nb` and shortcut tile.
- Notifications (off by default) per §11.11, with an Open action.
- Launcher/provider test: `/nb pho` opens the quick panel already filtered.
- Native context menu / action menu: mark older, save, copy link, browser.
- Mark feed older as read, with confirmation.
- Offline polish, stale badges, retry countdown.
- Free-mode focus fallback.

### 14.4 M3 — Full (post-MVP)

- Training UI (like/dislike, focus/hidden) using the classifier opinion API.
- Tags, notes, highlights.
- Add/remove/move feeds; OPML.
- Sharing/blurblogs.
- Search, date filters, dashboards.
- Images/thumbnails, image cache.
- OAuth.

Do not start M3 until M2 has been used daily for a week and the queue/rate-limit metrics are boring.

### 14.5 Release checklist

- [ ] `plugin_api = 56`; no API 57+ props (`ui.segmented`, `onKey` repeats, etc.).
- [ ] `noctalia plugins lint` 0 errors.
- [ ] `luau --check` (or `luau-analyze`) on every `.luau` file. No `lua5.4 loadfile`.
- [ ] Package only the plugin: `plugin.toml`, entries, `lib/`, `translations/en.json`, `README.md`,
      `thumbnail.webp`. Keep `PLAN.md`, `tools/` and `../docs/` out of the bundle.
- [ ] Silent-auth fixture passes: a 200 with `authenticated: false` shows the sign-in card, not dummy feeds.
- [ ] Mock harness passes.
- [ ] Live smoke passes on a test account.
- [ ] UI matrix: dark/light, 100%/200%, horizontal/vertical bar, small output, keyboard-only.
- [ ] Offline: cache, queue, restart, reconnect.
- [ ] 429 simulation and free-account test.
- [ ] `README.md` includes usage, entries, panel command, `/nb`, settings, dependencies, attribution, privacy.
- [ ] `thumbnail.webp` 960×540.
- [ ] `translations/en.json` resolves every `label_key`/`description_key`.
- [ ] Dependencies `curl`, `xdg-open` declared and explained.
- [ ] No secrets in files/logs/config exports.
- [ ] Version `0.1.0`; changelog.

---

## 15. Test plan

### 15.1 Unit (Luau runtime; a plain-Lua subset only if that is an explicit constraint)

- `feeds.normalize`: nested folders, root bare ids, counts, folder paths, social skipped.
- `stories.has_more`: full page + empty page, hidden stories, page 400, free `code: 0`.
- `queue`: coalescing read/unread/star/unstar, batching, restart, poison intent.
- `ratelimit`: buckets, priority, 429 backoff, global pause, reset.
- `html`: scripts/iframes stripped; links only `http(s)`; entities; code blocks; empty output fallback.
- `protocol`: command `id` dedupe, stale-reply rejection, watchdog, service restart.
- `auth.guard`: `authenticated: false` on a 200 is an auth error, and `0:` feed ids are discarded.
- `queue.unreadTooOld`: `code: -1` rolls back the optimistic count and drops the intent once.
- `onKey` latch: repeated `pressed = true` for `s`/`m`/`u` fires once; a fresh press after release fires again.
- `time`: `story_timestamp` string; never parse localized dates.
- `snapshot`: payload size under cap; no cookie/password fields.

### 15.2 Contract fixtures

Capture real responses (redacted) for:

- `/api/login` success/error
- `/reader/feeds` (premium, free, empty, `authenticated: false` with dummy feeds)
- `/reader/refresh_feeds`
- `/reader/starred_counts`
- `/reader/feed/:id` (unread, focus, starred, page 2, empty-with-has_more)
- `/reader/river_stories` (premium, free `code: 0`)
- `/reader/starred_stories`
- `/reader/unread_story_hashes` (focus)
- `/reader/mark_story_hashes_as_read` success / code -1
- `/reader/mark_story_hash_as_starred` / unstarred
- `/rss_feeds/original_text` success / failed
- 401/403/429/500/404 bodies

Store under `tools/fixtures/`; no cookies, usernames, or private feed titles.

### 15.3 Mock harness

Follow the Todoist `tools/mock_phase1.lua` pattern:

- Stub `noctalia.*`, `ui.*`, and the state channel.
- Load the real service/panel/launcher modules.
- Drive commands exactly as the shell would.
- Cover: auth failure, boot refresh, feed normalization, page load, read queue, offline, 429, service restart,
  panel tree render, launcher results, widget text.

### 15.4 Live smoke (test account only)

1. `curl` login; capture cookie; verify `authenticated`.
2. Signed out, call `/reader/feeds` and `/reader/starred_stories`: confirm the 200-with-dummy-data case is
   detected (`authenticated: false`, `0:` feed ids) and never rendered.
3. `GET /reader/feeds`; compare unread total; compare `starred_count` with `/reader/starred_counts`.
4. Load one feed page; load river page.
5. Mark one test story read; verify `code: 1`; mark unread.
6. Star and unstar one story; clean up.
7. Fetch `original_text` for one story.
8. Logout; verify 401/403, and that the next `/reader/feeds` is treated as signed out, with local cleanup.

Do not run destructive tests (mark all, mark older) on a real account. Use a dedicated test feed/account.

### 15.5 UI matrix

- Dark/light; 100%/200% scale.
- Horizontal and vertical bar; widget count/glyph.
- Quick panel on a small output; reader panel clamped (v0.2).
- Keyboard-only v0.1 flow: open, j/k, Enter/o, m, s, 1/2/3, h, ctrl+r. Add t, r, f, y in v0.2.
- Mouse flow: click rows, tabs, buttons, context menu.
- Auth: bad password, missing curl, paste cookie, expired session.
- Free vs premium; empty feed; all-read feed; saved empty.
- Offline, 429, 500, malformed JSON, cache corrupt.
- Suspend/resume; plugin reload; service restart.

### 15.6 Performance budgets

| Metric | Budget |
|---|---|
| Cached panel open | < 300 ms |
| Keypress to selection | < 50 ms |
| Page render | < 16 ms off the UI thread |
| State payload | < 100 KB |
| Memory | < 30 MB |
| Disk cache | < 8 MB |
| Idle requests | < 20/hour |
| Active requests | < 60/min, < 500/5 min |

### 15.7 Security tests

- `strings`/grep the cache/logs for the password and cookie after login.
- `ls -l` session/temp files: 0600.
- Config export with credentials: no password/cookie.
- URL opener rejects `file://`, `javascript:`, and shell metacharacters.
- HTML converter strips `<script>`, `<iframe>`, `onerror=`, `javascript:`.
- `curl` argv contains no password.
- Sign-out removes every credential file.

---

## 16. Risks and open questions

| Risk / unknown | Impact | Likelihood | Mitigation | Needs |
|---|---|---|---|---|
| `ui.markdown` link behavior | Users cannot click links | Medium | Test in M0; `o`/`y` always work; render URLs as text | M0 |
| `noctalia.state` copies large tables | Lag/CPU with big pages | Medium | Publish summaries only; 30 stories; article separate | M1 |
| Focus river filter differs from per-feed | Focus tab empty/wrong | Medium | Documented value; M0 confirms the river; one hash-fetch fallback branch | M0 |
| Free saved/focus behavior unknown | Dead tab for free users | Medium | Test free account; hide/explain | M0 |
| `curl` missing | Password login impossible | Low | Paste-cookie fallback; clear message | M1 |
| No response headers | No `Retry-After` | High | Conservative backoff; global pause | M1 |
| Cookie on disk | Local credential exposure | High | 0600; sign-out deletes; no logs; document | M1 |
| Password in memory | Brief exposure | Medium | Never store; clear fields; temp 0600 | M1 |
| HTML conversion fidelity | Ugly/broken articles | Medium | Conservative converter; fallback plain text; original browser | M1 |
| 100-row list performance | Sluggish panel | Medium | Page 30; measure M0; chunk | M0 |
| Panel key chord names | Keys don't arrive | Medium | Test manifest chords; fallback buttons | M0 |
| Key auto-repeat | Holding `s`/`m` fires the action many times | High | Latch `heldChord` until `pressed = false`; test held keys in M0 | M0 |
| Launcher toggle edge | Panel closes instead of opens | Low | `nb.open.quick` + `nb.nav`; test | M2 |
| Self-hosted TLS | Connection fails on a broken chain | Low | HTTPS only; `allow_insecure_tls` stays hard-coded false | M1 |
| API shape changes | Breakage | Low | Fixtures; status/code checks; version in UA | Ongoing |
| Community review | Rejected for QML/deps/attribution | Low | Pure Luau; declare curl/xdg-open; credit | M1 |
| Notification API from service | Toasts don't fire | Low | Test; fallback widget status | M2 |
| Free-tier UX | Confusing paywall | Medium | Explain and offer feed picker | M1 |
| Reader panel cost | Delays the daily driver | Medium | Already v0.2; not on the v0.1 critical path | M2 |
| User wants images | MVP feels plain | Medium | Defer; alt text; roadmap | Post |

### Decisions I would make now

- Auth: password + `curl`, paste-cookie fallback, OAuth later.
- Read on open: 1 s dwell in the reading view; selection alone does not mark.
- Cache: snapshot + queue, not full offline.
- Reader panel: v0.2, after the quick panel is used daily. `ui.markdown` quality gates it, not the calendar.
- Notifications: off by default, M2.
- Focus count: lazy; no number until the first focus page loads, then a 5-minute floor (`30+` when full).
- Auth panel: separate, no outside-click dismissal.

### Open questions

1. Plugin author/id: `<author>/newsblur`; folder `newsblur/`. Confirm the author segment.
2. Does `ui.markdown` open links, or only render them? M0 decides.
3. Are saved stories available on a free account? M0 decides.
4. Should the free "All" tab auto-select the first unread feed, or always show the paywall card? Default: card + Choose feed.
5. Is `curl` acceptable as a dependency for a personal plugin, or should cookie-paste be the only v0.1 auth? Default: both.

Settled, not open: reader panel is v0.2; dwell is 1 s and resets on `j`/`k`; notifications use `refresh_feeds`;
launcher is `/nb`; `focus` is a documented filter with a single fallback branch.

**The top five unknowns to close in M0,** in order: cookie capture through `curl`; `ui.markdown` fidelity on real
articles; key capture and auto-repeat; the free-account river (3 stories, `code: 0`); silent-auth 200s.

### What would change this plan

- If `ui.markdown` cannot render real articles or links, the reader panel becomes a plain-text viewer and the
  browser becomes the primary reader.
- If `noctalia.http` cannot send a `Cookie` header to NewsBlur for some reason, the whole native-HTTP approach
  falls back to `curl` for every request (slower, more process churn, but feasible).
- If the service cannot notify, notifications move to a widget-only status.
- If panel key capture is unreliable, the UI becomes mouse-first with a smaller key set.
- If the free river behavior changes, the free-mode card and feed fallback are revisited.

---

## 17. Appendix

### A. Endpoint cheat sheet (MVP)

| Purpose | Endpoint | Params/notes |
|---|---|---|
| Login | `POST /api/login` | form `username`, `password`; `code: 1`; cookie |
| Logout | `POST /api/logout` | best effort |
| Premium | `GET /profile/is_premium` | `is_premium`, `is_premium_archive` |
| Feeds/folders | `GET /reader/feeds` | counts, folders, `starred_count`; require `authenticated: true` |
| Counts poll | `GET /reader/refresh_feeds` | ≤1/min self-imposed |
| Feed page | `GET /reader/feed/:id` | `limit=30`, `page`, `read_filter`, `order=newest` |
| River | `GET /reader/river_stories` | `feeds`, `read_filter`, `limit=30`, `page` |
| Focus hashes | `GET /reader/unread_story_hashes` | `read_filter=focus` |
| Saved | `GET /reader/starred_stories` | `limit` (server default 10; pass 30 explicitly), `page` |
| Saved counts | `GET /reader/starred_counts` | primary source for the Saved tab count |
| Mark read | `POST /reader/mark_story_hashes_as_read` | repeated `story_hash`; idempotent |
| Mark unread | `POST /reader/mark_story_hash_as_unread` | repeated `story_hash` |
| Star | `POST /reader/mark_story_hash_as_starred` | `story_hash` (v0.1 sends one; endpoint accepts several) |
| Unstar | `POST /reader/mark_story_hash_as_unstarred` | `story_hash` (same batching caveat) |
| Mark feed older | `POST /reader/mark_feed_as_read` | `feed_id`, `cutoff_timestamp`, `direction=older` |
| Full text | `GET /rss_feeds/original_text` | `story_hash`; `failed` flag |

### B. File tree

```
newsblur/
├── PLAN.md                  # this plan; exclude from the packaged plugin
├── plugin.toml
├── service.luau
├── widget.luau
├── quick.luau
├── auth.luau                # auth panel
├── reader.luau              # v0.2
├── launcher.luau            # v0.2
├── shortcut.luau            # v0.2
├── lib/
│   ├── api.luau
│   ├── auth.luau
│   ├── cache.luau
│   ├── feeds.luau
│   ├── html.luau
│   ├── http.luau
│   ├── protocol.luau        # v0.2
│   ├── queue.luau
│   ├── ratelimit.luau       # v0.2
│   ├── session.luau
│   ├── snapshot.luau        # v0.2
│   ├── stories.luau
│   ├── time.luau
│   └── ui/
│       ├── theme.luau
│       ├── tabs.luau
│       ├── story_row.luau
│       ├── article.luau
│       ├── picker.luau
│       ├── signin.luau
│       ├── states.luau
│       └── footer.luau
├── translations/
│   └── en.json
├── tools/
│   ├── mock_runtime.lua
│   ├── fixtures/
│   └── smoke-newsblur.sh
├── README.md
└── thumbnail.webp
```

### C. Manifest sketch

```toml
plugin_api = 56

id          = "<author>/newsblur"
name        = "NewsBlur"
version     = "0.1.0"
author      = "<author>"
license     = "MIT"
icon        = "rss"
description = "Read NewsBlur from Noctalia."
tags        = ["bar", "panel", "launcher", "service", "shortcut", "network", "productivity", "utility"]
dependencies = ["curl", "xdg-open"]

[[setting]]
key = "server"
type = "string"
label_key = "settings.server.label"
description_key = "settings.server.description"
default = "https://www.newsblur.com"

# ... sync_minutes, mark_read_on_open, show_badge, notifications only.
# page size, dwell, default tab, bulk confirm and allow_insecure_tls are constants in v0.1.

[[service]]
id = "core"
entry = "service.luau"

[[widget]]
id = "button"
entry = "widget.luau"

[[panel]]
id = "quick"
entry = "quick.luau"
width = 460
height = "content"
max_height = 640
placement = "attached"
position = "auto"
open_near_click = true
keyboard_focus = "exclusive"
dismiss_on_outside_click = true
capture_keys = ["j", "k", "shift+j", "shift+k", "g", "shift+g", "Return", "space",
                "h", "r", "m", "u", "s", "t", "o", "y", "f", "1", "2", "3",
                "ctrl+r", "question"]

[[panel]]
id = "reader"
entry = "reader.luau"
width = 880
height = 620
placement = "floating"
position = "center"
keyboard_focus = "exclusive"
capture_keys = ["j", "k", "shift+j", "shift+k", "g", "shift+g", "Return", "space",
                "shift+space", "m", "u", "s", "t", "o", "y", "f", "1", "2", "3",
                "ctrl+r", "question"]

[[panel]]
id = "auth"
entry = "auth.luau"
width = 420
height = "content"
max_height = 480
placement = "floating"
position = "center"
keyboard_focus = "exclusive"
dismiss_on_outside_click = false

[[launcher_provider]]
id = "feeds"
entry = "launcher.luau"
prefix = "nb"
glyph = "rss"
debounce_ms = 200

[[shortcut]]
id = "tile"
entry = "shortcut.luau"
```

v0.1 declares only `core`, `button`, `quick` and `auth`; add the reader, launcher and shortcut blocks (and
`r` plus the reader-only chords) when M2 starts. Keep `capture_keys` in sync with the keys the build actually
handles; an unhandled captured key is worse than a missing one.

### D. Translation keys (initial)

- `settings.server.label` / `.description`
- `settings.sync_minutes.label` / `.description`
- `settings.mark_read_on_open.label` / `.description`
- `settings.show_badge.label` / `.description`
- `settings.notifications.label` / `.description`
- `panel.quick.title`, `panel.reader.title`, `panel.auth.title`
- `tabs.unread`, `tabs.focus`, `tabs.saved`
- `status.offline`, `status.rate_limited`, `status.queued`, `status.syncing`, `status.synced`
- `auth.username`, `auth.password`, `auth.sign_in`, `auth.cookie`, `auth.cookie_help`, `auth.expired`
- `story.mark_read`, `story.mark_unread`, `story.save`, `story.unsave`, `story.open`, `story.full_text`,
  `story.copy_link`
- `empty.caught_up`, `empty.no_saved`, `empty.sign_in`, `empty.no_feeds`
- `error.network`, `error.server`, `error.unauthorized`, `error.rate_limit`, `error.full_text`, `error.too_old`
- `notif.title`, `notif.open`, `notif.mark_read`
- `paywall.title`, `paywall.body`, `paywall.choose_feed`
- `help.title`, `help.keys`

Use `noctalia.tr` and `noctalia.trp`; no hard-coded English in panels.

### E. References

- `../docs/opencode-findings.md` — authoritative API shapes and rate limits.
- `../docs/auth.md` — auth decision and security constraints.
- `../docs/more-info.md` — attribution, MVP exclusions, self-hosted, test-first advice.
- `../docs/files/How.dc.html` — service/panel architecture and build order.
- `../docs/files/Main.dc.html`, `Full.dc.html`, `Extras.dc.html` — UI intent.
- Noctalia docs: manifest, entries, declarative UI, runtime API, plugin API versions.
- Community plugins README: pure Luau, no QML, dependencies, README/thumbnail requirements.
- Any installed API-56 plugin with a service and a panel, read locally — manifest tables, state channel, mock
  harness and HTTP wrapper patterns. Use it to close appendix F; do not copy it wholesale.

### F. API-56 assumptions to re-verify before coding

These were taken from the upstream research against installed plugins, but those plugin sources are **not in
this repository**. Treat the table as a checklist, not as proof: open your installed Noctalia plugin set and
confirm each row before the first commit. A mismatch here invalidates more of this plan than any API detail.

| Assumption | What to check locally |
|---|---|
| `[[setting]]` / `[[service]]` / `[[panel]]` / `[[widget]]` / `[[launcher_provider]]` / `[[shortcut]]` are the right manifest tables | A working API-56 `plugin.toml`; also confirm whether settings are `[[setting]]` or `[[settings]]` |
| `plugin_api = 56` is the installed API | The shell's plugin API value and its changelog |
| `capture_keys` is a real panel key, declared as a TOML array | Any panel plugin's manifest |
| Panels implement `onKey(chord, pressed)` and auto-repeat while held | A panel that handles held keys; test a held `s` in M0 |
| `noctalia.http` is callback-based, returns status + body, and exposes **no response headers** | The runtime docs or an installed plugin that shells out to `curl` for headers |
| Headers are an array of `"Name: value"` strings, and `Cookie` is set by hand | One HTTP call site |
| `follow_redirects = false` is supported | Same call site |
| `ui.scroll` supports `revealKey` | A long-list panel |
| `ui.markdown` takes `{ text = ... }` and how it treats links | A panel that renders Markdown; test 20 articles in M0 |
| `ui.input` supports `password = true`, `focus`, `onSubmit`, `submitOnEnter` | A settings/search form |
| `noctalia.runAsync(argvTable, cb)` and `noctalia.commandExists(name)` exist | A service that shells out |
| Services implement `onExit`, `onSuspend`, `onResume` | A background service |
| `ui.segmented` is later than API 56 | Grep the installed set; the plan uses `ui.button` either way |
| `state.set` may not re-notify for an equal value (why commands carry a fresh `id`) | Two rapid identical commands; if it re-notifies, the `id` is harmless insurance |

Re-check this table whenever the API version moves. It is the cheapest regression test for the foundation of
the plan, and it is deliberately written as checks rather than citations.

---

*This plan is deliberately non-final. The M0 spike should be allowed to delete whole sections of it.*
