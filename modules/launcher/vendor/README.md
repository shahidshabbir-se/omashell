# Vendored launcher ranking

`Ranker.js` and `Frecency.js` are byte-identical copies of the launcher
ranking core from [oma-cast](https://github.com/typecraft-dev/oma-cast),
pinned to commit `fdae22c38001ccf008d4d420e4350c054cc55f45` (2026-11-01).
Do not edit them. Their bytes, pin, and SHA256 checksums live in `UPSTREAM`;
updates go through `scripts/vendor-launcher-update.sh`.

Upstream ships these two files as plain scripts with no imports or
`require()` calls, so there is nothing else to vendor. They only use the
language built-ins `Date.now`, `Math`, `Number`, `String`, `Array`,
`JSON`-free `localeCompare`, and `Array.prototype.sort`. Both files export
through the `module.exports` guard for Node tests; in QML, import the files
directly and call the top-level functions.

License: MIT, copyright (c) 2026 typecraft and omacast contributors. The full
notice is in [`LICENSES/omacast.txt`](../../../LICENSES/omacast.txt).

## Integration API

### `Ranker.rank(candidates, query, options) -> [{ candidate, record }]`

Ranks the candidate objects for a query and returns them best first. Each
result keeps the caller's `candidate` object plus a `record` with the match
diagnostics (`title`, `titleMatch`, `titleScore`, `subtitle`, `keywords`,
`alias`, `searchTerm`, `frecency`, `isMatching`, ...).

Candidate fields used by the ranker:

| Field | Meaning |
| --- | --- |
| `id`, `type`, `title` | Identity and display fields. `type` is one of `application`, `command`, `quicklink`, `menu-bar`, `preference`, `file`, `calendar-event`, `contact`; unknown types get priority 0. |
| `subtitle`, `keywords`, `alternateTitles`, `alias`, `bundleId` | Secondary match text. `bundleId` only matches when the query contains a dot. |
| `frecency`, `openedAt`, `searchTerms`, `boostedTerms` | Ranking signals. `frecency` defaults to `1`; `searchTerms` is `[{ term, at }]` and expires after 17 days. |
| `pinPriority`, `sortHeuristic`, `alwaysMatching` | Placement controls. Pinned results sort first; `alwaysMatching` keeps a result visible for every query. |

Options:

| Option | Default | Meaning |
| --- | --- | --- |
| `nowMs` | `Date.now()` | Clock used to expire search terms. Pass a fixed value in tests. |
| `sensitivity` | `"medium"` | `"low"`, `"medium"`, or `"high"` fuzzy-match threshold. |
| `literalQueryDots` | `false` | When true, `.` in the query must match a literal dot instead of any separator. |
| `fleaHits` | unset | Precomputed per-id match data for the upstream native search path. Omit it for pure JS ranking. |

An empty query sorts pinned results first, then by frecency, alias, type,
and title.

### `Frecency.recordVisit(entry, nowMs, searchTerm) -> { anchor, openedAt, searchTerms }`

Returns the next frecency entry for a launched candidate. Pass the previous
entry (or `null`), the launch time in milliseconds, and the search text that
led to the launch (`""` to record none). The returned `anchor` is a
second-based timestamp; `searchTerms` is deduplicated, lowercased, ordered
oldest first, and capped at `Frecency.MAX_SEARCH_TERMS` (20).

Store the result, then convert it back to a ranking signal:

```js
const entry = Frecency.recordVisit(previous, Date.now(), query)
const frecency = Frecency.score(entry.anchor, Date.now() / 1000)
const ranked = Ranker.rank(
  candidates.map((candidate) => ({
    ...candidate,
    frecency,
    openedAt: entry.openedAt,
    searchTerms: entry.searchTerms
  })),
  query,
  { nowMs: Date.now() }
)
```

`score()` returns `1` for unvisited or malformed anchors and halves about
every 10 days. Each visit adds 100 to the decayed score. `visit(anchorSec,
nowSec)` returns the new anchor, `SEARCH_TERM_WINDOW_MS` is the 17-day search
term window, and `LAMBDA`/`VISIT_BONUS` expose the decay constants.

## Verify and update

Verification is offline and needs only `sha256sum` (plus `node` for syntax
checking):

```sh
./scripts/vendor-launcher-verify.sh
```

The updater fetches a specific full commit SHA, prints the hash changes and a
unified diff, and only writes after confirmation or `--yes`:

```sh
./scripts/vendor-launcher-update.sh --commit <40-character-sha> --dry-run
./scripts/vendor-launcher-update.sh --commit <40-character-sha>
```

Review the upstream license whenever the pin moves, then run
`./scripts/vendor-launcher-verify.sh`, the launcher tests, and `./lint.sh`.

## Tests

Upstream ranker and frecency tests are adapted only in their import path:

```sh
node tests/launcher/vendor-ranker.test.js
node tests/launcher/vendor-frecency.test.js
node tests/launcher/vendor-api.test.js
node tests/launcher/vendor-integrity.test.js
```
