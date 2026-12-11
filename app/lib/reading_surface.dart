import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'interaction_contract.dart';
import 'reading_contract.dart';

/// Identity of a completed local viewport observation. It cannot turn a page.
class ReadingViewportObservation {
  const ReadingViewportObservation._({
    required this.resourceId,
    required this.contentDigest,
    required this.revision,
    required this.viewport,
    required this.scrollOffset,
  });
  final String resourceId, contentDigest;
  final int revision;
  final Size viewport;
  final double scrollOffset;
}

/// An optional in-process, read-only probe for one active reader at a time.
class ReadingViewportProbe {
  Object? _owner;
  ReadingViewportObservation? Function()? _read;
  ({String blockId, int scalarOffset})? Function(ReadingViewportObservation)?
  _next;

  ReadingViewportObservation? observe() => _read?.call();
  bool isCurrent(ReadingViewportObservation observation) =>
      identical(observe(), observation);

  /// Read-only, scroll-mode estimate from the live viewport. No advance
  /// occurs. Unsupported or exhausted geometry returns null.
  ({String blockId, int scalarOffset})? nextBoundary(
    ReadingViewportObservation observation,
  ) => _next?.call(observation);

  void _bind(
    Object owner,
    ReadingViewportObservation? Function() read,
    ({String blockId, int scalarOffset})? Function(ReadingViewportObservation)
    next,
  ) {
    if (_owner == null || identical(_owner, owner)) {
      _owner = owner;
      _read = read;
      _next = next;
    }
  }

  void _unbind(Object owner) {
    if (identical(_owner, owner)) {
      _owner = null;
      _read = null;
      _next = null;
    }
  }
}

/// The meaning of a resolved, explicit reading request. This is not an
/// utterance recognizer or an authority grant.
enum ReadingContinuationIntent {
  advanceOnce,
  showManualControl,
  hideManualControl,
}

/// An opaque, one-use request for one rendered observation and one handle.
class ReadingContinuationRequest {
  const ReadingContinuationRequest._(this._intent, this._observation);

  final ReadingContinuationIntent _intent;
  final ReadingViewportObservation _observation;
}

/// Separate opt-in, write-capable handle for one local reader. The caller
/// supplies an observation, never the destination. No sensor or UI binding.
class ReadingContinuationHandle {
  bool _used = false;
  Object? _owner;
  ReadingViewportObservation? Function()? _read;
  bool Function(ReadingViewportObservation)? _advance, _showControl;
  bool Function()? _hideControl;
  ReadingContinuationRequest? _pending;

  bool get hasBeenBound => _used;

  /// Call only for an explicit, resolved user intent on this reader.
  /// New requests supersede older ones, even without a viewport change.
  ReadingContinuationRequest? prepare(
    ReadingContinuationIntent intent,
    ReadingViewportObservation observation,
  ) {
    if (!identical(_read?.call(), observation)) return null;
    return _pending = ReadingContinuationRequest._(intent, observation);
  }

  /// Withdraw a pending decision without changing the visible reader.
  bool cancel(ReadingContinuationRequest request) {
    if (!identical(_pending, request)) return false;
    _pending = null;
    return true;
  }

  /// Consume the exact request once; neither reflow nor a new route can
  /// retarget it to a different observation.
  bool apply(ReadingContinuationRequest request) {
    if (!cancel(request) || !identical(_read?.call(), request._observation)) {
      return false;
    }
    return switch (request._intent) {
      ReadingContinuationIntent.advanceOnce => advance(request._observation),
      ReadingContinuationIntent.showManualControl => showControl(
        request._observation,
      ),
      ReadingContinuationIntent.hideManualControl => hideControl(),
    };
  }

  bool _perform(bool accepted) {
    if (accepted) _pending = null;
    return accepted;
  }

  bool advance(ReadingViewportObservation observation) =>
      _perform(_advance?.call(observation) ?? false);

  /// Explicitly request a repeatable, local control for the active reader.
  bool showControl(ReadingViewportObservation observation) =>
      _perform(_showControl?.call(observation) ?? false);

  bool hideControl() => _perform(_hideControl?.call() ?? false);

  void _bind(
    Object owner,
    ReadingViewportObservation? Function() read,
    bool Function(ReadingViewportObservation) advance,
    bool Function(ReadingViewportObservation) showControl,
    bool Function() hideControl,
  ) {
    if (!_used) {
      _used = true;
      _owner = owner;
      _read = read;
      _advance = advance;
      _showControl = showControl;
      _hideControl = hideControl;
    }
  }

  void _unbind(Object owner) {
    if (identical(_owner, owner)) {
      _owner = null;
      _pending = null;
      _read = null;
      _advance = null;
      _showControl = null;
      _hideControl = null;
    }
  }
}

/// Explicitly supplied local demonstration only. No Home entry, network, model,
/// authentication, save, page-number state, or mutation of caller-owned progress.
class ReadingSurface extends StatefulWidget {
  const ReadingSurface({
    super.key,
    required this.resource,
    required this.readingState,
    required this.fontCapabilities,
    this.coverTitle,
    this.access,
    this.viewportProbe,
    this.continuation,
    this.alignAnchorAtTop = false,
    this.onContinue,
  });
  final Map<String, dynamic> resource, readingState, fontCapabilities;

  /// Optional display-only metadata. Never enters the resource or its anchor.
  final String? coverTitle;
  final ValueListenable<bool>? access;
  final ReadingViewportProbe? viewportProbe;
  final ReadingContinuationHandle? continuation;
  final bool alignAnchorAtTop;
  final bool Function(
    ReadingViewportObservation,
    ({String blockId, int scalarOffset}),
  )?
  onContinue;

  @override
  State<ReadingSurface> createState() => _ReadingSurfaceState();
}

class _ReadingSurfaceState extends State<ReadingSurface>
    with WidgetsBindingObserver {
  late final ScrollController _scroll;
  final _readingParagraphKey = GlobalKey();
  final _readingViewportKey = GlobalKey();
  int _epoch = 0;
  String? _layout;
  ({String placement, Color background, int revision})? _placedPaint;
  bool _foreground = true;
  ({String resourceId, String digest, String title})? _cover;
  bool _coverOpened = false;
  ({
    int epoch,
    String id,
    String digest,
    int revision,
    Size size,
    ModalRoute<dynamic>? route,
  })?
  _laidOut;
  ReadingViewportObservation? _observation;

  bool _controlRequested = false, _controlRefreshPending = false;
  ReadingViewportObservation? _controlObservation;
  int _controlGeneration = 0;

  void _retireObservation() {
    _observation = null;
    _scheduleControlRefresh();
  }

  void _accessChanged() {
    if (widget.access?.value == false) _controlRequested = false;
    _retireObservation();
  }

  bool _showControl(ReadingViewportObservation observation) {
    if (_controlRequested ||
        widget.onContinue == null ||
        !identical(_observeViewport(), observation) ||
        !_canAdvance(observation)) {
      return false;
    }
    setState(() {
      _controlRequested = true;
      _controlGeneration++;
      _controlObservation = observation;
    });
    return true;
  }

  bool _hideControl() {
    if (!mounted || !_controlRequested) return false;
    setState(() {
      _controlRequested = false;
      _controlObservation = null;
    });
    return true;
  }

  void _scheduleControlRefresh() {
    if ((!_controlRequested && _controlObservation == null) ||
        _controlRefreshPending) {
      return;
    }
    _controlRefreshPending = true;
    final binding = WidgetsBinding.instance;
    binding.addPostFrameCallback((_) {
      _controlRefreshPending = false;
      if (!mounted) return;
      final observed = _controlRequested ? _observeViewport() : null;
      final ready = observed != null && _canAdvance(observed) ? observed : null;
      if (!identical(ready, _controlObservation)) {
        setState(() => _controlObservation = ready);
      }
    });
    binding.ensureVisualUpdate();
  }

  bool _canAdvance(ReadingViewportObservation observation) =>
      _scroll.hasClients &&
      observation.scrollOffset < _scroll.position.maxScrollExtent - 0.01 &&
      _nextBoundary(observation) != null;

  ReadingViewportObservation? _observeViewport() {
    final frame = _laidOut;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (!mounted ||
        frame == null ||
        frame.epoch != _epoch ||
        !_foreground ||
        widget.access?.value == false ||
        frame.route?.isCurrent == false ||
        (phase != SchedulerPhase.idle &&
            phase != SchedulerPhase.postFrameCallbacks) ||
        !_scroll.hasClients) {
      return null;
    }
    final position = _scroll.position;
    if (!position.hasPixels ||
        !position.hasContentDimensions ||
        position.isScrollingNotifier.value ||
        position.outOfRange ||
        !frame.size.isFinite ||
        frame.size.isEmpty) {
      return null;
    }
    return _observation ??= ReadingViewportObservation._(
      resourceId: frame.id,
      contentDigest: frame.digest,
      revision: frame.revision,
      viewport: frame.size,
      scrollOffset: position.pixels,
    );
  }

  ({int clusters, int utf16}) _hiddenPrefix(
    RenderParagraph render,
    Characters text,
    double viewportTop,
  ) {
    final items = text.iterator;
    var clusters = 0, start = 0;
    while (items.moveNext()) {
      var count = 1, end = start + items.current.length;
      while (count < 64 && items.moveNext()) {
        count++;
        end += items.current.length;
      }

      // Only the single-span reader uses this fast path. A grapheme-aligned
      // selection's max-height boxes cover the same lines as the per-cluster
      // queries. Drop only a nonempty group with every box above the clip.
      // Once a group is uncertain, keep the original scan for the remainder.
      final boxes = render.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
        boxHeightStyle: BoxHeightStyle.max,
      );
      final above =
          boxes.isNotEmpty &&
          boxes.every((box) {
            final lower = render.localToGlobal(box.toRect().bottomLeft).dy;
            return lower.isFinite && lower <= viewportTop + 0.01;
          });
      if (!above) break;
      start = end;
      clusters += count;
    }
    return (clusters: clusters, utf16: start);
  }

  ({String blockId, int scalarOffset})? _nextBoundary(
    ReadingViewportObservation observation,
  ) {
    if (!identical(_observeViewport(), observation)) return null;
    final render = _readingParagraphKey.currentContext?.findRenderObject();
    final view = _readingViewportKey.currentContext?.findRenderObject();
    if (render is! RenderParagraph ||
        view is! RenderBox ||
        !render.attached ||
        !view.attached ||
        !render.hasSize ||
        !view.hasSize ||
        render.textDirection != TextDirection.ltr) {
      return null;
    }
    final top = view.localToGlobal(Offset.zero).dy;
    final bottom = view.localToGlobal(Offset(0, view.size.height)).dy;
    if (!top.isFinite || !bottom.isFinite || bottom <= top) return null;

    // This is an explicit read over the validated, bounded excerpt, not per
    // frame work. Actual line-height boxes keep one line from being split
    // by differences between adjacent glyph heights.
    final text = render.text.toPlainText().characters;
    final span = render.text;
    final hidden =
        observation.scrollOffset >= view.size.height &&
            span is TextSpan &&
            (span.children?.isEmpty ?? true)
        ? _hiddenPrefix(render, text, top)
        : (clusters: 0, utf16: 0);
    final visible = hidden.clusters == 0 ? text : text.skip(hidden.clusters);
    var offset = hidden.utf16;
    var fullLineWasVisible = false;
    for (final cluster in visible) {
      final end = offset + cluster.length;
      final boxes = render
          .getBoxesForSelection(
            TextSelection(baseOffset: offset, extentOffset: end),
            boxHeightStyle: BoxHeightStyle.max,
          )
          .where((box) => box.right > box.left && box.bottom > box.top);
      if (boxes.isNotEmpty) {
        final visibleBoxes = boxes
            .map(
              (box) => (
                direction: box.direction,
                top: render.localToGlobal(box.toRect().topLeft).dy,
                bottom: render.localToGlobal(box.toRect().bottomLeft).dy,
              ),
            )
            .where((box) => box.bottom > top + 0.01);
        if (visibleBoxes.any((box) => box.direction != TextDirection.ltr)) {
          return null; // Mixed-direction boundary needs a separate contract.
        }
        if (visibleBoxes.any((box) => box.bottom > bottom + 0.01)) {
          return fullLineWasVisible
              ? readingRenderedBoundary(widget.resource, offset)
              : null;
        }
        if (visibleBoxes.isNotEmpty &&
            visibleBoxes.every((box) => box.top >= top - 0.01)) {
          fullLineWasVisible = true;
        }
      }
      offset = end;
    }
    return null; // At end of the excerpt.
  }

  bool _advance(ReadingViewportObservation observation) {
    // The return from _nextBoundary is derived on this same route, and the
    // host also checks the exact source revision before accepting it.
    if (_scroll.hasClients &&
        observation.scrollOffset >= _scroll.position.maxScrollExtent - 0.01) {
      return false;
    }
    final next = _nextBoundary(observation);
    if (next == null || widget.onContinue?.call(observation, next) != true) {
      return false;
    }
    // Retire synchronously, before a second call or a frame can run.
    _retireObservation();
    _epoch++;
    _layout = null;
    return true;
  }

  @override
  void initState() {
    super.initState();
    _scroll = ScrollController(
      onAttach: (position) {
        position.isScrollingNotifier.addListener(_retireObservation);
      },
      onDetach: (position) {
        position.isScrollingNotifier.removeListener(_retireObservation);
      },
    );
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_retireObservation);
    widget.access?.addListener(_accessChanged);
    widget.viewportProbe?._bind(this, _observeViewport, _nextBoundary);
    widget.continuation?._bind(
      this,
      _observeViewport,
      _advance,
      _showControl,
      _hideControl,
    );
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didUpdateWidget(ReadingSurface old) {
    super.didUpdateWidget(old);
    if (!identical(old.viewportProbe, widget.viewportProbe)) {
      old.viewportProbe?._unbind(this);
      widget.viewportProbe?._bind(this, _observeViewport, _nextBoundary);
    }
    if (!identical(old.continuation, widget.continuation)) {
      old.continuation?._unbind(this);
      widget.continuation?._bind(
        this,
        _observeViewport,
        _advance,
        _showControl,
        _hideControl,
      );
      _controlRequested = false;
      _controlObservation = null;
    }
    if (!identical(old.access, widget.access)) {
      old.access?.removeListener(_accessChanged);
      widget.access?.addListener(_accessChanged);
      _controlRequested = false;
      _controlObservation = null;
    }
    if (old.resource['resourceId'] != widget.resource['resourceId'] ||
        old.resource['contentDigest'] != widget.resource['contentDigest']) {
      _controlRequested = false;
      _controlObservation = null;
    }
    _retireObservation();
    _epoch++;
    _layout = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) _controlRequested = false;
    _retireObservation();
    _epoch++;
    _layout = null;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _epoch++;
    WidgetsBinding.instance.removeObserver(this);
    widget.viewportProbe?._unbind(this);
    widget.access?.removeListener(_accessChanged);
    widget.continuation?._unbind(this);
    _scroll.removeListener(_retireObservation);
    _scroll.dispose();
    super.dispose();
  }

  Widget _message(String value) => SingleChildScrollView(
    padding: const EdgeInsets.all(16),
    child: Text(value, key: const Key('reading-unsupported')),
  );
  @override
  Widget build(BuildContext context) {
    final r = validatedReadingResource(widget.resource),
        s = validatedReadingState(widget.resource, widget.readingState);
    final route = ModalRoute.of(context), current = route?.isCurrent ?? true;
    final title = widget.coverTitle;
    final cover =
        r == null ||
            s == null ||
            title == null ||
            title.trim().isEmpty ||
            title.length > 160 ||
            RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(title)
        ? null
        : (
            resourceId: r['resourceId'] as String,
            digest: r['contentDigest'] as String,
            title: title,
          );
    if (_cover != cover) {
      _cover = cover;
      _coverOpened = false;
      _placedPaint = null;
    }
    Widget body;
    if (r == null || s == null) {
      _epoch++;
      _layout = null;
      _placedPaint = null;
      body = _message('资源或阅读状态无效；不会替换原位置。');
    } else {
      final p = s['presentation'];
      if (!readingFontAvailable(p, widget.fontCapabilities) ||
          p['fontRef'] != 'SummonPreviewSC') {
        _epoch++;
        _layout = null;
        _placedPaint = null;
        body = _message('此字体当前不支持；保留原阅读状态，不自动换字体。');
      } else if (p['flow'] != 'scroll' || p['pageControls'] == true) {
        _epoch++;
        _layout = null;
        _placedPaint = null;
        body = _message('分页与翻页控件尚未实现；此演示仅支持明确选择的滚动阅读。');
      } else if (cover != null && !_coverOpened) {
        _epoch++;
        _layout = null;
        final epoch = _epoch;
        body = SingleChildScrollView(
          key: const Key('reading-cover'),
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Text(
                cover.title,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              FilledButton(
                key: const Key('reading-open-cover'),
                onPressed: () {
                  if (!mounted ||
                      epoch != _epoch ||
                      _cover != cover ||
                      _coverOpened ||
                      widget.access?.value == false ||
                      !_foreground ||
                      !current ||
                      (route != null && !route.isCurrent)) {
                    return;
                  }
                  setState(() {
                    _coverOpened = true;
                    _epoch++;
                  });
                },
                child: const Text('开始阅读'),
              ),
            ],
          ),
        );
      } else {
        final background = Color(
          0xff000000 |
              int.parse((p['background'] as String).substring(1), radix: 16),
        );
        final foreground = background.computeLuminance() > 0.179
            ? Colors.black
            : Colors.white;
        final style = TextStyle(
          fontFamily: 'SummonPreviewSC',
          fontSize: 18 * p['textScalePermille'] / 1000,
          height: 1.6,
          color: foreground,
        );
        final blocks = r['blocks'] as List;
        final text = blocks
            .map((b) => b['text'] as String)
            .join(readingBlockSeparator);
        var anchorOffset = 0;
        for (final b in blocks) {
          if (b['id'] == s['anchor']['blockId']) {
            anchorOffset += readingCaretUtf16(
              b['text'],
              s['anchor']['scalarOffset'],
            );
            break;
          }
          anchorOffset +=
              (b['text'] as String).length + readingBlockSeparator.length;
        }
        final span = TextSpan(text: text, style: style),
            scaler = MediaQuery.textScalerOf(context),
            direction = Directionality.of(context);
        body = ColoredBox(
          color: background,
          child: LayoutBuilder(
            builder: (context, box) {
              final width = math.max(1.0, box.maxWidth - 32),
                  height = box.maxHeight;
              final placement =
                  '${interactionCanonical([s['resourceId'], s['contentDigest'], s['anchor']])}'
                  '|${box.maxWidth}|$height|${scaler.scale(style.fontSize!)}'
                  '|$direction|$current|$_foreground|${widget.alignAnchorAtTop}';
              final signature = '${interactionCanonical(s)}|$placement';
              final revision = s['revision'] as int;
              if (signature != _layout) {
                _layout = signature;
                _retireObservation();
                final epoch = ++_epoch;
                final painter = TextPainter(
                  text: span,
                  textDirection: direction,
                  textScaler: scaler,
                )..layout(maxWidth: width);
                final position = painter.getOffsetForCaret(
                  TextPosition(offset: anchorOffset),
                  Rect.zero,
                );
                final lineHeight = painter.preferredLineHeight;
                painter.dispose();
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted ||
                      epoch != _epoch ||
                      _layout != signature ||
                      widget.access?.value == false ||
                      !_foreground ||
                      !current ||
                      (route != null && !route.isCurrent) ||
                      !_scroll.hasClients) {
                    return;
                  }
                  final target =
                      (position.dy +
                              16 -
                              (widget.alignAnchorAtTop
                                  ? 0
                                  : math.max(0, (height - lineHeight) / 3)))
                          .clamp(0.0, _scroll.position.maxScrollExtent);
                  final prior = _placedPaint;
                  // A single color-only revision is a repaint, not navigation.
                  // The new observation still replaces the prior revision.
                  if (prior == null ||
                      prior.placement != placement ||
                      prior.background == background ||
                      revision != prior.revision + 1) {
                    _scroll.jumpTo(target);
                  }
                  _placedPaint = (
                    placement: placement,
                    background: background,
                    revision: revision,
                  );
                  if (widget.viewportProbe != null && _epoch == epoch) {
                    _laidOut = (
                      epoch: epoch,
                      id: s['resourceId'] as String,
                      digest: s['contentDigest'] as String,
                      revision: s['revision'] as int,
                      size: Size(box.maxWidth, height),
                      route: route,
                    );
                    _scheduleControlRefresh();
                  }
                });
              }
              final paragraph = RichText(
                key: const Key('reading-text'),
                text: span,
                textDirection: direction,
                textScaler: scaler,
              );
              final view = SingleChildScrollView(
                key: const Key('reading-viewport'),
                controller: _scroll,
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: width,
                  child: widget.viewportProbe == null
                      ? paragraph
                      : KeyedSubtree(
                          key: _readingParagraphKey,
                          child: paragraph,
                        ),
                ),
              );
              if (widget.viewportProbe == null) return view;
              return NotificationListener<ScrollMetricsNotification>(
                onNotification: (notification) {
                  if (notification.depth == 0) _retireObservation();
                  return false;
                },
                child: KeyedSubtree(key: _readingViewportKey, child: view),
              );
            },
          ),
        );
      }
    }
    final activation =
        _controlRequested &&
            current &&
            _foreground &&
            widget.access?.value != false
        ? _controlObservation
        : null;
    final controlGeneration = _controlGeneration;
    return Scaffold(
      appBar: AppBar(
        title: const Text('只读本地阅读演示'),
        actions: [
          if (_controlRequested &&
              current &&
              _foreground &&
              widget.access?.value != false)
            _ReadingContinueAction(
              // The pointer recognizer is retired with its observation; its
              // parent keeps keyboard focus without retargeting pending keys.
              pointerKey: ValueKey((controlGeneration, activation)),
              dismiss: () {
                if (mounted &&
                    _foreground &&
                    widget.access?.value != false &&
                    (route?.isCurrent ?? true) &&
                    controlGeneration == _controlGeneration) {
                  _hideControl();
                }
              },
              activate: activation == null
                  ? null
                  : () {
                      if (_controlRequested &&
                          controlGeneration == _controlGeneration &&
                          identical(_controlObservation, activation)) {
                        _advance(activation);
                      }
                    },
            ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) => Column(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * .4,
              ),
              child: const SingleChildScrollView(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    '仅显示显式提供的本地文本。尚未保存阅读进度；来源声明不等于已取得或已核验。',
                    key: Key('reading-demo-notice'),
                  ),
                ),
              ),
            ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }
}

/// Focus belongs to the requested control, not to one rendered observation.
/// The nested Material button still owns pointer and semantics activation.
class _ReadingContinueAction extends StatefulWidget {
  const _ReadingContinueAction({
    required this.pointerKey,
    required this.activate,
    required this.dismiss,
  });
  final Key pointerKey;
  final VoidCallback? activate;
  final VoidCallback dismiss;

  @override
  State<_ReadingContinueAction> createState() => _ReadingContinueActionState();
}

class _ReadingContinueActionState extends State<_ReadingContinueAction> {
  bool _focused = false;
  ({
    PhysicalKeyboardKey physical,
    LogicalKeyboardKey logical,
    VoidCallback activate,
  })?
  _pressed;

  KeyEventResult _onKey(FocusNode focus, KeyEvent event) {
    final key = event.logicalKey;
    final dismiss = key == LogicalKeyboardKey.escape;
    if (!focus.hasPrimaryFocus ||
        (!dismiss &&
            key != LogicalKeyboardKey.space &&
            key != LogicalKeyboardKey.enter &&
            key != LogicalKeyboardKey.numpadEnter)) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent &&
        !event.synthesized &&
        (_pressed == null || dismiss)) {
      // Escape supersedes an advance key that has not been released.
      final action = dismiss ? widget.dismiss : widget.activate;
      if (action != null) {
        _pressed = (
          physical: event.physicalKey,
          logical: key,
          activate: action,
        );
      }
    } else if (event is KeyUpEvent) {
      final pending = _pressed;
      if (pending?.physical == event.physicalKey) {
        _pressed = null;
        // The captured action still validates its original control request.
        if (!event.synthesized && pending?.logical == key) {
          pending?.activate();
        }
      }
    }
    return KeyEventResult.handled; // Held keys don't repeat or scroll the page.
  }

  @override
  Widget build(BuildContext context) => Focus(
    debugLabel: 'Reading continuation',
    descendantsAreFocusable: false,
    onKeyEvent: _onKey,
    onFocusChange: (focused) {
      if (!focused) _pressed = null;
      if (mounted && _focused != focused) {
        setState(() => _focused = focused);
      }
    },
    child: FilledButton(
      key: widget.pointerKey,
      style: _focused
          ? FilledButton.styleFrom(
              side: BorderSide(
                color: Theme.of(context).colorScheme.onSurface,
                width: 2,
              ),
            )
          : null,
      onPressed: widget.activate,
      child: const Text('继续阅读'),
    ),
  );
}
