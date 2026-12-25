// Cut rules, shared by the panel (live counts) and the builder, so the number you
// see is the number of clips you get. All ranges are source frames, [start, end).
(function (root) {
  function planCut(events, options) {
    const { fps, start, end, unit, before, after, dedupe, every } = options;
    const frames = (value) => Math.round(unit === 'frames' ? value : value * fps);
    const pre = frames(before);
    const post = Math.max(frames(after), pre === 0 ? 1 : 0);
    const kept = [];
    let overlaps = 0;
    for (const event of events) {
      const range = { start: Math.max(start, event.frame - pre), end: Math.min(end, event.frame + post), event: event.frame };
      if (range.end <= range.start) continue;
      // Compare with the last clip kept, not the last break: in fast mining every
      // break overlaps the next one, and most of them still deserve a clip.
      if (dedupe && kept.length && range.start < kept[kept.length - 1].end) overlaps++;
      else kept.push(range);
    }
    const ranges = kept.filter((_, i) => i % every === 0);
    return { ranges, overlaps, frames: ranges.reduce((sum, r) => sum + r.end - r.start, 0) };
  }

  // Resolve 21 places source frame f at trunc(f / fps * fps), which lands one frame
  // early for some f (509 at 30 fps). Widen to the nearest frame that lands exactly.
  function safeRange(start, end, fps) {
    const lands = (f) => Math.trunc((f / fps) * fps) === f;
    while (start > 0 && !lands(start)) start--;
    while (!lands(end)) end++;
    return [start, end];
  }

  const api = { planCut, safeRange };
  if (typeof module !== 'undefined') module.exports = api;
  else root.cutRules = api;
})(typeof window === 'undefined' ? globalThis : window);
