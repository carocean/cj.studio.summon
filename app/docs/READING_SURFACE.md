# Explicit local read-only surface

`ReadingSurface(resource:, readingState:, fontCapabilities:)` is an independently
supplied widget, not a Home entry, book application or resource provider. There is no
HTTP client, model adapter, owner/context authority, durable progress or save operation.
It does not modify the supplied state, even after manual scrolling. A future host must
explicitly provide/revalidate resources, authorize state transitions and decide whether
to persist progress. Returning to this widget makes the supplied canonical anchor visible;
it does not claim that a later manually scrolled position was recorded.

The Dart validators mirror `runtime/src/reading-surface.js` C1 schemas and size/scalar
bounds. `generate_reading_vectors.mjs` produces checked-in vectors using that actual
Node implementation. Content digests identify supplied literal blocks, not downloaded
raw source bytes or verified book editions. The synthetic examples are not real books.

Only `flow:scroll` with `pageControls:false` is implemented. Other requested flows or
controls display a clear unsupported message, never fake character-count pagination
or fabricated buttons. The current renderer accepts only registered `SummonPreviewSC`
when explicitly present in host-supplied font capabilities. Unsupported fonts preserve
the external state but do not silently render the document in a substituted font.
Availability claims and font registration are not evidence of complete Unicode coverage;
the SC face has missing emoji/extended characters. Unsupported presentation notices
are UI text, not a claim that the requested document font was loaded.

Blocks are joined with two presentation-only newlines. The canonical block/scalar offset
is converted to UTF-16 only for Flutter layout. A TextPainter and the rendered RichText
share exact text, style, width, scaler and direction. Position is computed from actual
layout, not page number or fixed character width. Scalar positions inside a combining
grapheme remain unchanged; caret layout may show the whole glyph. No segmentation
or glyph completeness claim follows from scalar-valid data. The renderer uses literal
TextSpan content without recognizers, HTML, templates or executable URLs.

Each pending post-frame scroll is bound to the validated resource digest/state revision,
input generation, viewport/style signature and route/lifecycle epoch. Superseded, hidden,
background or disposed callbacks cannot apply a stale position. Reflow and explicit
return recalculate where the same anchor should be visible; neither rewrites it.

Tests load the existing local SC asset, use real RenderParagraph/TextPainter geometry
at different widths/heights and scales, and assert the anchor is inside the viewport.
They also exercise replacement, unavailable font/flow, lifecycle, literal markup and
malformed schemas. The no-business-HTTP test only covers this widget's operations. It
is not a browser engine network audit: Web fallback fonts and CSP behavior remain a
separate verification task. No real-model, browser, source-license, camera or gesture
verification is claimed by this slice.

The geometry tests preload the bundled SC face before layout. Arbitrary asynchronous
font installation/replacement after first layout is not part of this slice: no font-load
generation is tracked, so those changes are not yet proven to preserve anchor visibility.
The host must not treat a capability ID as proof that an arbitrary late-loaded font has
settled. Adding such a font lifecycle is a separate tested integration step.

`test/reading_compile_probe.dart` is an explicit compile-only target containing
an encoded copy of the first Node synthetic vector. It is not a default route,
a deployed reader, or browser runtime acceptance. Default application builds may
tree-shake this standalone surface; the probe separately checks Web compilation.

### Unicode anchor fidelity

The trusted excerpt compiler records absolute UTF-8 byte ranges; reading state
keeps a block ID and Unicode scalar offset. Flutter converts that offset to UTF-16
and, for layout only, projects positions inside a grapheme (such as an
ideographic variation sequence or CRLF) to its leading boundary. Neither the
source text nor the stored anchor changes. An offline synthetic byte-to-screen
fixture exercises reflow, sparse blocks and exact text; this is not acceptance
of a particular edition, a Lishu font, pagination, or native gestures.

### Optional presentation-only cover

A caller can explicitly supply a short plain-text `coverTitle`. Opening the
cover is a local action that reveals the exact supplied block/scalar anchor
(the first block for a new runtime state, or the supplied position on resume).
It does not create a source block, advance a page, write progress, or grant
access. A replacement document or title resets the offer; stale callbacks
cannot reveal it. Reflow for the same document and title does not reopen it.
No default Home entry, edition artwork, voice, or native gesture is enabled.

## Stand-in host integration (v0.4.0)

An embedding Flutter host can pass a reading-specific
`ValueListenable<bool>` as `SummonApp.localReadingAccess`. It must
explicitly call `CreatureHomeController.presentLocalReading` with the locally
available compiled resource, matching reading state, font capabilities, and
optional display-only cover title. There is no default entry or automatic
activation. The resource and exact anchor are validated and snapshotted before
the route opens. A different active route is not replaced.

Revocation, replacement of the access source, or leaving the foreground
dismisses the reading route. Restoring access or foreground does not reopen it.
The reader does not make a request, write progress, or enable either sensor.
The host remains responsible for whether it may display the source and for
providing an independently obtained excerpt. This is not a verified book
catalog, voice routing, page turning, or native-device acceptance.

### Refreshing a local route's appearance

Pass a new `LocalReadingAppearanceHandle` as `appearance` when explicitly
opening a reader. While that exact route is foreground and still authorized,
`handle.apply(snapshot)` accepts a complete validated reading state only for
the same resource, same scalar anchor, unchanged flow/controls and next
revision. Rejected edits leave the current reader alone. The route continues
to support only its bundled preview font. Accepted color and scales update
the presentation without reopening the cover, and reflow keeps the supplied
anchor in view. The handle cannot be reused for another opening, including
after revocation. No model, network, save or automatic backend binding is
added; the trusted host supplies snapshots explicitly.

A trusted host that only wants to change appearance can instead call
`handle.edit(LocalReadingAppearanceEdit(expectedRevision: …))` with one or
more explicit `background`, `fontRef`, or `textScalePermille` values. This
builds the next state from the reader's current state; the request cannot
carry reading content, anchor, flow or navigation fields. The expected
revision must exactly match the active revision. Invalid fields, unavailable
fonts, empty/unchanged edits and late commands are rejected atomically. An
accepted edit advances the same revision as `apply`; neither entry point may
overwrite a newer change. For example, from known current revision 1, an
explicit request to apply the supplied color and scale is:

```dart
handle.edit(const LocalReadingAppearanceEdit(
  expectedRevision: 1,
  background: '#ddeeff',
  textScalePermille: 1500,
));
```

The caller still owns intent handling. This is not wired to a microphone,
speech recognition, a model, a backend or persisted preferences.

### Explicit scroll destination

A trusted local host may separately pass a fresh
`LocalReadingNavigationHandle` as `navigation` when opening a reader. Its
`goTo(LocalReadingGoTo(...))` method requires the exact resource ID, content
digest, current revision, and existing block ID and Unicode scalar offset.
The destination may be the inclusive end of a block. The renderer keeps the
canonical offset (including one inside a grapheme cluster) and projects it
to a visual caret. Appearance, text, and controls are unchanged. Successful
moves share the appearance edit's revision; invalid, repeated, stale, or
retired requests do not change the reader. There is no inferred turn or
permanent control. This is a scroll-position primitive, not a next-page
action: the latter must derive its destination from the current measured
layout and reject stale layout generations.

### Layout-relative boundary evidence

`flutter test test/reading_layout_reflow_test.dart` renders the reader with
the bundled font and an unchanged synthetic source, canonical anchor and
host revision. The test samples grapheme-aligned selection box geometry from
the actual Flutter paragraph against the actual viewport. Narrow, wide and
narrow measurements check that the first clipped cluster can move on reflow,
then return to the same logical UTF-16 position. The test pairs successive
measurements with a generation so a relative action from an older frame
cannot reuse an obsolete offset, even if its old geometry later returns.

The generation is a test witness, not a production layout hook. Selection
bounds illustrate clipping; they are not page partitioning and include no
bidi/vertical coverage or paging behavior.
Future paging must derive contiguous, grapheme-safe forward progress from the
live layout, reject old layout generations, and distinguish end of source.
Nothing here adds controls, audio, gestures, dwell or persistent progress.

For that later boundary, `readingRenderedBoundary` converts a grapheme
boundary in the joined UTF-16 display string into the exact block and
Unicode-scalar offset. It returns null for an invalid resource, a position
inside a grapheme (including a surrogate pair), the interior of an inserted
block separator, or an out-of-range position. Exact block ends are valid,
including end of source; a caller must not infer a successor from that
alone. The reflow witness round-trips both measured candidates. This mapping
does not replace the intentional inside-cluster canonical go-to behavior.

### Observing a completed viewport

A trusted local host can supply a `ReadingViewportProbe` when opening the
reader and call `observe()` after the text viewport has completed layout.
It returns an opaque-identity observation of the exact source digest,
reading revision, viewport size, and scroll offset. Use `isCurrent`
before relying on an earlier observation. The cover, invalid/retired or
non-current route, background, revoked access, and unsettled scroll do
not emit a usable observation. Returning to a prior viewport geometry or
scroll coordinate does not revive an earlier observation.

This read-only in-process check adds no permanent control, page-turn
behavior, input/voice binding, external reporting, or persistence. A later
page-relative command must derive a valid forward destination from the
current rendered layout in addition to checking observation identity.

After a successful observation, `nextBoundary(observation)` can preview a
continuation anchor in supported left-to-right scroll layout. It samples
actual paragraph selection boxes with full-line height and compares them
to the current viewport. It only reports the first bottom-clipped
grapheme after visible full-line content, translated back to the source
block and Unicode-scalar address. It returns null for retired observations,
unsupported direction, pagelets with no complete visible line, or end
of the excerpt. This read-only scan is bounded by the compiled resource
limit and runs only on explicit calls. It does not change the scroll
position or claim a production page-turn behavior.


### Explicit continuation in scroll mode (v0.4.0)

A trusted host may supply a separate `ReadingContinuationHandle` alongside
`ReadingViewportProbe` when presenting an authorized local reading route.
Pass the current observation to `advance`; the destination comes from that
same route's rendered text, not from the caller. A successful request changes
only the in-memory canonical anchor and revision and aligns the continuation
near the top, bounded by the scroll extent. Same-revision stale layout/scroll
observations, replay, revocation, and exhaustion do not advance the reader.
Changing appearance retains continuation alignment; explicit absolute scroll
navigation still uses contextual alignment. This adds no persistent control,
voice/gesture dispatch, page numbering, network call, or saved progress.


### Requested manual continuation control (v0.4.0)

An authorized local host may call `showControl(observation)` on the exact
active reader's `ReadingContinuationHandle`. The reader adds an action to its
existing bar without moving the text viewport. The request persists for that
reader, so every deliberate press does not need another host request. A press
consumes the one active rendered observation; reflow or scroll retires the action
until a valid successor is measured again. Replacing the action's widget identity
on reflow also cancels a held pointer instead of directing it to the new frame.
Old callbacks cannot resolve a new observation. `hideControl()`, withdrawal, or
leaving the reader ends the control; a viewport with no successor cannot advance.
This is not automatic page turning, true pagination, native assistive-technology
validation, or a home-screen/default control.


A keyboard user can Tab to the requested control. Each complete Enter or
Space press advances once and focus remains within the requested control.
Holding a key across reflow, losing focus, or triggering repeat events does
not borrow a newer continuation. Pointer and standard button semantics are
still attached to the presented action. This behavior is covered with actual
Flutter focus and key events, not validated on native assistive technology.

### Resolved local requests (v0.4.0)

An explicitly authorized host can prepare one typed request for the current
observation: advance once, show the repeatable manual control without moving,
or hide that control without moving. Only the issuing handle can apply it, once.
Preparing a newer request replaces the previous pending request, and a host can
cancel a pending request without touching the UI. Applying a stale request does
not fall back to the latest viewport. Nothing changes on the avatar home.

This is the in-process Flutter boundary after intent resolution. No audio,
transcript, model output, automatic inference or remote message is connected
to this boundary. Widget tests inject already-resolved events and exercise
the actual reader opened by SummonApp, not speech recognition.

### Deep-scroll boundary cost (v0.4.0)

The local single-span reader may discard a prefix in groups of 64
graphemes when every rendered max-height box of a nonempty group is
above the current viewport. The first group touching or ambiguously
related to the viewport re-enters the unchanged cluster-by-cluster scan.
The same read-only boundary rules, source block/scalar anchors, reflow
retirement and unsupported mixed-direction handling still apply. This is
not a cache: each request measures the current layout, including a scroll
or resize at the same canonical revision.

To reproduce from the Flutter app directory:

```sh
flutter test --no-pub --concurrency=1 --reporter expanded test/reading_boundary_cost_test.dart
```

The widget benchmark uses the actual SummonApp reader, near-limit
synthetic excerpts, three scroll positions and 15 measured probes after
three warm-ups per position. It compares the exact returned anchor with
a linear reference over real layout boxes; mixed direction and a same-
revision width change are also covered. Printed box queries are counts
for that reference; printed times are measured from the production
probe in the test host. No threshold is imposed on wall-clock results.
This does not measure physical-device frame rate or real books.

In paired runs on the same Linux Flutter widget-test host, the 90%
scroll median fell from 123.8 to 7.9 ms in the 7,600-scalar CJK-first
fixture and from 124.3 to 8.3 ms in the 7,568-scalar Latin-first fixture,
with identical block/scalar anchors. At the start of the excerpt, the
optimization is bypassed. These measurements are not device guarantees.
