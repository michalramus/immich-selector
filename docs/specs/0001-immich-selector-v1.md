# Immich Selector v1

## Problem Statement

I have thousands of photos and videos in Immich that need culling, and Immich gives
me no way to do it.

The workflow I want is the one Lightroom gave me: a filmstrip along the bottom, a
large viewer above, arrow keys to move through the set, and one key to say "this
one survives". At the end, everything I didn't pick is gone. Immich inverts this —
I can select assets to delete, but I cannot select the assets to keep and delete
the remainder, which is the only way to cull a large set quickly.

It is worse in Albums. My family shares Albums, and several people upload into
them. When I try to clear one out, Immich refuses to delete the Assets I don't
Own, so an Album I believed I had cleaned still holds everyone else's copies of
the same event. There is no indication of what was skipped or why.

The same problem exists on the main timeline. I want to say "show me everything
from 2020 that isn't in any Album" and cull that, and I can't — I can filter the
timeline, but I cannot make a culling pass over the result.

And culling is a long job. I need to stop halfway through a 4,000-Asset year, come
back tomorrow, and still have my decisions. If somebody added photos to the Album
overnight, I need to be told, not silently handed a set I think I have finished.

## Solution

A desktop application that holds an API key for each **Account** in the household
and runs a culling pass over a **Review Set**.

Pick a **Source** — one **Album**, or a **Timeline Query** such as "2020, not in
any Album, photos only" — and the app gathers every matching **Asset** from every
configured Account into one chronological stream. A filmstrip sits at the bottom,
the current Asset fills the viewer, arrow keys move, and `space` marks **Keep**.
Nothing else is pressed. Passing over an Asset you have actually looked at means
**Discard**; an Asset that merely flashed past under a held arrow key stays
**Unreviewed**, because it was never seen.

When the pass is done, **Execute** shows what will happen, grouped by **Owner**,
and refuses to run while anything is Unreviewed. Then every Discard is moved to
Immich's **Trash** using its own Owner's Account — which is the part Immich cannot
do for you. Assets whose Owner has no configured Account are **Locked Assets**:
reviewable, never deleted, and named in the report along with whose key you need.

Marks live in a local database, so the library is untouched until Execute, a
**Review Session** survives being closed, and reopening one refetches the Source
and tells you what changed underneath you.

## User Stories

### Accounts and setup

1. As a Reviewer, I want to enter my Immich server URL on first launch, so that the app knows which instance to work against.
2. As a Reviewer, I want to add an Account by pasting an Immich API key, so that the app can act as that user.
3. As a Reviewer, I want each key validated the moment I add it, so that I find out immediately if it is wrong rather than at Execute time.
4. As a Reviewer, I want to see the display name and email of the Account a key belongs to, so that I can confirm I pasted the right one.
5. As a Reviewer, I want my keys stored in the OS keychain rather than a plain file, so that an API key with delete rights is not sitting readable on disk.
6. As a Reviewer, I want to add, rename and remove Accounts from a settings screen at any time, so that I am not forced to get it right on first launch.
7. As a Reviewer, I want to change the server URL later, so that I can follow my instance when it moves.
8. As a Reviewer, I want to be told which Immich server version I am connected to, so that I know whether my instance supports the search API this app relies on.
9. As a Reviewer with one Account, I want the app to work normally without ever mentioning multi-Account concepts, so that the simple case stays simple.

### Choosing an Album as the Source

10. As a Reviewer, I want to browse the Albums visible to my Accounts, so that I can pick one to cull.
11. As a Reviewer, I want to see each Album's Asset count and date range before I start, so that I know what I am committing to.
12. As a Reviewer, I want to see, before starting, which Owners contributed to an Album and how many Assets each contributed, so that I know in advance whose Assets I will and will not be able to delete.
13. As a Reviewer, I want to be warned when an Album contains Assets from an Owner I have no key for, so that I can go and get that key before spending an hour reviewing.
14. As a Reviewer, I want to start a Review Session over an Album with one action, so that there is no setup ceremony between deciding and reviewing.

### Choosing a Timeline Query as the Source

15. As a Reviewer, I want to cull by year with a single click, so that "everything from 2020" takes no filter-building.
16. As a Reviewer, I want to narrow to a month or an arbitrary date range, so that I can cull a holiday rather than a year.
17. As a Reviewer, I want a toggle for "not in any Album", so that I can find the Assets that no curation has ever touched.
18. As a Reviewer, I want to restrict the set to photos only or videos only, so that I can cull video with video's rhythm and photos with photos'.
19. As a Reviewer, I want archived Assets excluded by default, so that things I have already put away do not come back.
20. As a Reviewer, I want to filter by rating, so that I can sweep up everything I never rated.
21. As a Reviewer, I want to filter by whether an Asset has recognised people in it, so that I can cull landscapes and screenshots separately from pictures of family.
22. As a Reviewer, I want to filter by file size, so that I can hunt down the handful of huge videos eating my disk.
23. As a Reviewer, I want to filter by favourite status, so that I can exclude Assets I have already judged.
24. As a Reviewer, I want to choose which Accounts a Timeline Query covers, so that I can cull my own 2020 without wading through my partner's.
25. As a Reviewer, I want the Assets from every included Account merged into one chronological stream, so that duplicate copies of the same moment sit next to each other and I can pick the best one.
26. As a Reviewer, I want each Asset badged with its Owner, so that I always know whose copy I am looking at.
27. As a Reviewer, I want to see the total count a Timeline Query matched before I start reviewing, so that I can tighten the filter if it is unmanageable.

### Reviewing

28. As a Reviewer, I want a filmstrip at the bottom of the window showing the Assets around the current one, so that I have the same spatial sense of position Lightroom gives me.
29. As a Reviewer, I want the current Asset shown large above the filmstrip, so that I can actually judge it.
30. As a Reviewer, I want `→` and `←` to move to the next and previous Asset, so that reviewing is one-handed and continuous.
31. As a Reviewer, I want `space` to mark the current Asset as Keep, so that the common action is the easiest key on the keyboard.
32. As a Reviewer, I want `space` on an Asset already marked Keep to unmark it, so that I can correct myself without a second key.
33. As a Reviewer, I want never to have to mark an Asset for deletion, so that culling is one keypress per survivor and nothing per casualty.
34. As a Reviewer, I want a clear visual mark on Kept Assets in both the viewer and the filmstrip, so that I can see my decisions at a glance.
35. As a Reviewer, I want Unreviewed, Keep and Discard to be visually distinct in the filmstrip, so that I can see how far I have actually got.
36. As a Reviewer, I want to hold `→` and spin through the set quickly without that marking anything as seen, so that scanning for position is not the same gesture as judging.
37. As a Reviewer, I want an Asset to count as reviewed only once I have actually lingered on it, so that the Unreviewed count means something.
38. As a Reviewer, I want a running count of Keep, Discard and Unreviewed on screen, so that I always know what Execute would do right now.
39. As a Reviewer, I want `N` to jump to the next Unreviewed Asset, so that finishing a partially-done Session does not mean scrolling past work I have done.
40. As a Reviewer, I want `=` and `-` to zoom the current photo in and out, so that I can check focus before keeping a shot.
41. As a Reviewer, I want `0` to fit the photo to the window and `1` to show it at 100%, so that I can flip between judging composition and judging sharpness.
42. As a Reviewer, I want to pan a zoomed photo by dragging, so that I can check a face in the corner of the frame.
43. As a Reviewer, I want zoom level to persist as I move between Assets, so that I can compare the same detail across a burst.
44. As a Reviewer, I want `cmd+Z` to undo my last mark, so that a mistaken keypress is not a decision.
45. As a Reviewer, I want the filename, capture date, Owner and basic camera details of the current Asset available on screen, so that I can tell two near-identical copies apart.

### Video

46. As a Reviewer, I want videos to start playing automatically and muted when I land on them, so that judging a clip costs no extra keypress.
47. As a Reviewer, I want videos to loop, so that a short clip gives me more than one chance to see it.
48. As a Reviewer, I want `space` to keep a video rather than pause it, so that the keep gesture never changes meaning with Asset type.
49. As a Reviewer, I want `K` to pause and resume playback, so that I can stop on a frame.
50. As a Reviewer, I want `J` and `L` to scrub backwards and forwards, so that I can skip to the part of a long clip that matters.
51. As a Reviewer, I want a draggable scrub bar with elapsed and total time, so that I can navigate a long video with the mouse when that is faster.
52. As a Reviewer, I want playback to be smooth and seekable on large original files, so that culling video is not an exercise in waiting.

### Grid and bulk actions

53. As a Reviewer, I want `G` to switch between the viewer and a full-window grid, so that I can work at the scale the task needs.
54. As a Reviewer, I want the grid and the viewer to share one selection and one current position, so that switching views never loses my place.
55. As a Reviewer, I want to select a range of Assets with `shift`+arrows, so that I can act on a run of similar shots at once.
56. As a Reviewer, I want to add and remove individual Assets from the selection with `cmd`+click, so that I can build an arbitrary set.
57. As a Reviewer, I want `cmd+A` to select everything in the Review Set, so that I can mark a whole set in one action.
58. As a Reviewer, I want rubber-band selection in the grid, so that picking twenty thumbnails is one gesture.
59. As a Reviewer, I want `space` on a selection to mark all of them Keep, so that an obvious run of keepers is one keypress.
60. As a Reviewer, I want `space` again on an all-Keep selection to clear all of them, so that the toggle behaves predictably in bulk.
61. As a Reviewer, I want `R` to mark a selection as Reviewed, so that Assets I judged from the grid stop blocking Execute.
62. As a Reviewer, I want `shift+R` to mark a selection Unreviewed, so that I can send a run back for a proper second look.
63. As a Reviewer, I want the count of selected Assets shown, so that I know the scale of a bulk action before I take it.

### Stacks and live photos

64. As a Reviewer, I want every member of a Stack to appear in the Review Set as its own entry, so that a burst can be culled down to its best frame.
65. As a Reviewer, I want to keep a RAW and discard its JPEG, so that Stacking does not force one decision on two files.
66. As a Reviewer, I want Stack members marked as belonging to a Stack, so that I understand why near-identical frames are adjacent.
67. As a Reviewer, I want the motion part of a live photo to follow its still automatically, so that keeping a live photo does not strand half of it.
68. As a Reviewer, I want hidden motion parts never shown as separate entries, so that the Review Set contains only things I would recognise as photos.

### Sessions

69. As a Reviewer, I want to close the app mid-pass and find my marks intact, so that a 4,000-Asset year can be culled over several evenings.
70. As a Reviewer, I want to see my open Review Sessions on launch with their progress, so that I can resume rather than start again.
71. As a Reviewer, I want the Source refetched when I resume, so that I am reviewing the Album as it is now, not as it was.
72. As a Reviewer, I want Assets added to the Source since I started to appear as Unreviewed, so that nothing new slips through as if I had judged it.
73. As a Reviewer, I want Assets that have vanished from the Source dropped from the Session, so that I do not review things that no longer exist.
74. As a Reviewer, I want a banner on resume saying what changed, so that I am not surprised by a count that moved while I was away.
75. As a Reviewer, I want my marks preserved across a resume even as the set around them changes, so that reopening never costs me work.
76. As a Reviewer, I want to abandon a Review Session and delete its marks, so that a pass I regret leaves nothing behind.
77. As a Reviewer, I want to run more than one Review Session over time without them interfering, so that I can cull an Album and a year independently.

### Execute

78. As a Reviewer, I want to open an Execute screen with `cmd+↵`, so that finishing a pass flows from the keyboard like the rest of the work.
79. As a Reviewer, I want Execute to show how many Assets are Keep, Discard, Unreviewed and Locked, so that I know exactly what is about to happen.
80. As a Reviewer, I want those counts broken down by Owner, so that I can see whose Assets I am about to trash.
81. As a Reviewer, I want Execute blocked while any Asset is Unreviewed, so that I cannot delete something I never looked at.
82. As a Reviewer, I want the explicit choice to treat all Unreviewed Assets as Discard, so that I can finish deliberately rather than being stuck.
83. As a Reviewer, I want to go back and review the Unreviewed Assets instead, so that the safe path is always available.
84. As a Reviewer, I want each Discard trashed by its own Owner's Account, so that an Album with four contributors actually gets cleared.
85. As a Reviewer, I want Locked Assets excluded from deletion and listed separately, so that I am never told something was deleted when it was not.
86. As a Reviewer, I want the report to name the Owners whose keys I am missing, so that I know exactly what to add to finish the job.
87. As a Reviewer, I want Discards moved to Immich's Trash rather than permanently deleted, so that a mistake is recoverable in Immich itself.
88. As a Reviewer, I want progress shown while Execute runs, so that I can tell a large job from a stuck one.
89. As a Reviewer, I want one failing Asset not to abort the deletion of the rest, so that a single bad Asset does not waste an evening's work.
90. As a Reviewer, I want failures listed individually with their reason, so that I can act on what actually went wrong.
91. As a Reviewer, I want a dry-run mode that reports exactly what would be deleted and changes nothing, so that I can trust the app before I let it touch my library.
92. As a Reviewer, I want every Execute to write a report file listing the Asset ids, Owners and filenames it trashed, so that even a mistaken run is recoverable by id.
93. As a Reviewer, I want to find those report files easily from the app, so that recovery does not start with a filesystem hunt.
94. As a Reviewer, I want a Session marked as executed afterwards, so that I cannot run the same deletion twice by accident.

### Remove from Album

95. As a Reviewer, I want to remove Discards from an Album while leaving the files in their Owners' libraries, so that I can curate an Album without deleting anybody's photos.
96. As a Reviewer, I want Remove from Album presented as plainly distinct from deletion, so that I never confuse tidying an Album with destroying Assets.
97. As a Reviewer, I want Remove from Album to work on Assets I do not Own when I have the rights, so that I can curate a shared Album completely.

### Performance and platform

98. As a Reviewer, I want thumbnails and previews cached on disk, so that a second pass over the same set is instant.
99. As a Reviewer, I want Assets ahead of me prefetched aggressively, so that holding the arrow key gives me a smooth spin rather than a slideshow of placeholders.
100. As a Reviewer, I want the cache to respect a size limit I can change, so that culling does not quietly fill my disk.
101. As a Reviewer, I want a Review Set of tens of thousands of Assets to open and scroll without stalling, so that "all of 2020" is a usable Source.
102. As a Reviewer, I want full resolution fetched only when I zoom past 100%, so that normal reviewing stays fast.
103. As a Reviewer, I want the app to run on macOS, Linux and Windows, so that I am not tied to one machine.
104. As a Reviewer, I want a clear message when the server is unreachable or a key has been revoked, so that I can tell a network problem from a permissions problem.

## Implementation Decisions

### Shape

- Flutter desktop application, built for macOS, Linux and Windows. Flutter SDK
  version pinned per project with **fvm**. Rationale and rejected alternatives in
  ADR-0001.
- **Riverpod** with code generation for state. The app is full of derived state —
  counts by Review State, current index, the prefetch window and its direction,
  Execute's per-Owner grouping — and that is computed, never hand-maintained.
- Feature-first module layout: an `accounts` feature, a `sources` feature, a
  `review` feature and an `execute` feature, over a core containing the Immich
  client, the local database and the media cache. No feature reaches into
  another's internals; shared concepts live in core.

### Immich client

- A hand-written client covering only the endpoints this app needs, with models
  carrying only the fields it reads. Generating a client from Immich's OpenAPI
  document was rejected: it needs a Java toolchain, produces overwhelmingly dead
  code, and makes every Immich release a large unreviewable diff.
- Authentication is the `x-api-key` header. There is no query-parameter form, so
  every media fetch — including video playback — must carry headers.
- Endpoints used: current user; list Albums; Album detail including contributor
  counts; metadata search; timeline buckets and bucket contents; Stack detail;
  Asset thumbnail; Asset original; Asset video playback; bulk Asset delete; bulk
  Album Asset removal.
- Search uses Immich's current `filter` + `cursor` form, not the fields deprecated
  in 3.2: album membership is a `hasAlbums` filter, dates are a `takenAt` range,
  and paging is cursor-based. Ordering is expressed through the current order
  field. A minimum supported server version is asserted at connect time, and the
  app refuses to run against an older instance rather than silently losing
  filters.
- Immich search has no Owner filter and returns only the key holder's own Assets.
  A Timeline Query is therefore one search per included Account, merged and sorted
  client-side into a single chronological stream. Album enumeration needs only one
  Account, since Album contents are visible to every member.
- Searches and bucket responses return a Stack's primary with a stub describing the
  Stack. Every stub is expanded through the Stack endpoint so members become
  individual Review Set entries (ADR-0005).
- Assets carrying a live-photo video reference are kept as one entry; the hidden
  motion Asset is excluded from the Review Set and its fate follows its still.

### Review Set and Review State

- A Review Set is an ordered list of entries, each pinned to an Asset id and the
  Owner id that decides who can delete it. Order is chronological by capture time
  across all Accounts.
- Review State is exactly one of Unreviewed, Keep, Discard. Discard is not stored
  as a mark: it is the meaning of a Reviewed Asset without Keep. Persisted state
  is therefore "has been Reviewed" plus "is Kept".
- **Dwell** earns Reviewed: an Asset becomes Reviewed after remaining current for
  roughly 250 ms, so a held arrow key condemns nothing (ADR-0004). Bulk Reviewed
  and Unreviewed actions are the manual override.
- Marking Keep implies Reviewed. Clearing Keep leaves the Asset Reviewed.
- Undo is a bounded stack of mark operations, including bulk ones, so a bulk
  action undoes as a single step.

### Local persistence

- SQLite through **drift**. Marks never go to Immich before Execute, and
  specifically never into `isFavorite` or a tag (ADR-0003).
- Stored: configured Accounts (identity and metadata only — keys live in the OS
  keychain); Review Sessions with their Source definition; per-Asset review rows;
  Execute outcomes.
- A Session's Source is stored as its definition, not its results, so resuming
  re-runs it.

### Resuming and diffing

- Resuming a Session re-runs its Source and diffs against stored rows: Assets
  present in both keep their state, Assets only in the new result enter as
  Unreviewed, Assets only in the stored set are dropped. The user is shown the
  counts that changed.

### Execute

- Discards are grouped by Owner and deleted through that Owner's key, in batches
  of 100, into Trash rather than permanently (ADR-0002).
- A failed batch is retried asset by asset so one rejected Asset cannot block the
  other 99.
- Unreviewed Assets block Execute until the user either reviews them or explicitly
  elects to treat them as Discard.
- Locked Assets are excluded from every delete and reported with their Owners
  named, sourced from the Album's contributor counts where available.
- Every run writes a JSON report — Asset ids, Owners, filenames, timestamps,
  outcomes — before and after the deletions, and a dry-run mode produces the same
  report while issuing no deletions.
- Remove from Album is a separate operation against the Album Asset endpoint,
  never reachable from the same confirmation as deletion.

### Media and caching

- Disk LRU cache with a configurable budget, defaulting to 2 GB. Thumbnail size
  backs the filmstrip and grid, preview size backs the viewer, and full size or
  original is fetched only when zoom passes 100%.
- Prefetch of 30 Assets ahead in the direction of travel, so holding an arrow key
  spins smoothly. This is a deliberate trade of memory and server load for
  responsiveness.
- Video plays through **media_kit** (libmpv) against the Asset video playback
  endpoint, with the API key supplied as an HTTP header. Linux requires system
  libmpv; macOS and Windows bundle it.
- API keys are stored in the OS keychain. Linux additionally requires a Secret
  Service implementation at runtime.

### Keymap

`→`/`←` move · `space` toggle Keep on current or selection · `=`/`-` zoom ·
`0` fit, `1` 100% · `G` grid ⇄ viewer · `shift`+`→`/`←` extend selection ·
`cmd`+click toggle one, `cmd+A` select all · `R`/`shift+R` mark selection
Reviewed/Unreviewed · `N` next Unreviewed · `K` play/pause, `J`/`L` scrub ·
`cmd+Z` undo · `cmd+↵` Execute.

## Testing Decisions

### What a good test looks like here

A test drives the app the way the Reviewer does and asserts what the Reviewer
would see or what Immich would receive. It never reaches for a provider's internal
field, a private method, or the shape of a cache entry. The question a test answers
is always "does holding the arrow key leave these Assets Unreviewed", never "is
this flag set".

### Seams

**One seam: the HTTP transport.** `ImmichClient` is constructed with a transport;
tests supply a fake that serves recorded Immich responses. Everything above it runs
its real production code — Review Set assembly, Stack expansion, Dwell, the
per-Owner Execute fan-out, Source diffing. The fake records the requests it
received, so tests assert the outgoing contract too: that search sends the current
`filter`/`cursor` form rather than the deprecated fields, and that deletes are
grouped by Owner and sent with the right key.

No other production abstraction exists for the sake of testing. In particular:

- drift runs against **in-memory SQLite**, which is the real database.
- Dwell is tested with **`fake_async`**, which controls timers through Zones, so no
  clock is injected into production code.
- The cache directory and Execute report path come from **`path_provider`'s test
  override**, redirected to a temporary directory.
- The keymap is exercised with **`WidgetTester` key events**, which is the real
  input path.

Choosing the seam at the `ImmichClient` interface instead was rejected: it makes
fakes marginally easier while leaving request construction — where Immich's
deprecated-field trap lives — completely untested.

### What gets tested

- Review Set assembly from each Source, including the per-Account search merge for
  a Timeline Query and Stack expansion into individual entries.
- Review State transitions: Keep toggling, Dwell earning Reviewed, a held arrow key
  leaving Assets Unreviewed, bulk Reviewed/Unreviewed, undo of single and bulk
  marks.
- Session persistence and the resume diff, including marks surviving while Assets
  appear and disappear around them.
- Execute: grouping by Owner, batching, per-Asset retry after a batch failure,
  Locked Assets never being deleted, Unreviewed blocking the run, dry run issuing
  no deletions, and report contents.
- The keymap, through real key events, including `space` meaning Keep on a video
  rather than play/pause.
- Client request construction against the current Immich API form, and the minimum
  server version check.

### Integration tests

A `docker-compose.test.yml` stands up a throwaway Immich instance so Execute — the
one irreversible path — can be proven end to end against a real server with junk
uploads. These tests are opt-in via environment variables and are never pointed at
a real library. The Reviewer's own server is not a test target under any
circumstance.

### Prior art

None: this is the repository's first code, so these tests establish the
conventions. Later work follows them rather than introducing new seams.

## Out of Scope

- **Permanent deletion.** Everything goes to Immich's Trash; emptying it is
  Immich's job.
- **Folder browsing by original path.** Immich's folder view helps neither of the
  problems above.
- **Multiple Immich servers.** One server URL for all Accounts; a cross-server
  Album is meaningless.
- **Portable Review Sessions.** Marks are local to one machine; no sync, no
  export/import between devices.
- **Mobile and web builds.** Desktop only.
- **Editing, uploading, Album creation, sharing, or any other library management.**
  This app reviews and deletes.
- **Writing anything to Immich besides trashing Discards and removing Assets from
  an Album.** No tags, no favourites, no ratings written back.
- **Semantic or face search as a Source.** People are available only as a filter on
  a Timeline Query.
- **Duplicate detection.** Merging a Timeline Query chronologically puts likely
  duplicates next to each other; judging them stays the Reviewer's job.

## Further Notes

The constraint that shapes this entire application is that Immich will not let any
account — administrators included — delete an Asset it does not Own. Multi-Account
support is not a convenience feature layered on top; it is the mechanism by which
the app's central promise works at all. Anything that weakens the link between an
Asset, its Owner and that Owner's key breaks the feature.

Immich's search API deprecated several fields in 3.2 in favour of a `filter` and
`cursor` form. This app targets the current form and asserts a minimum server
version, because silently ignoring a filter here means culling the wrong Assets.

Linux carries runtime dependencies macOS and Windows do not: system libmpv for
playback and a Secret Service implementation for key storage. These belong in the
Linux packaging instructions, not in the code.
