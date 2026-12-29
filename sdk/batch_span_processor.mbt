// A SpanProcessor that buffers finished sampled spans and exports them in
// batches.
//
// The processor is bounded: when the queue exceeds `max_queue_size` the oldest
// spans are dropped. A batch is exported synchronously as soon as the queue
// reaches `max_export_batch_size`, when `flush_interval_millis` has elapsed
// since the last export, and when `force_flush`/`shutdown` drain the queue.
//
// `flush_interval_millis` is only consulted when spans end or when `tick` is
// called; long-running applications that go quiet should call `tick` from
// their own loop (or use an async flush helper) to guarantee a timely export.

///|
pub struct BatchSpanProcessor {
  exporter : &SpanExporter
  max_queue_size : Int32
  max_export_batch_size : Int32
  flush_interval_millis : Int32
  // Fixed-capacity ring buffer: `head` is the index of the oldest buffered
  // span and `count` is how many spans are live. Once full, the oldest span is
  // overwritten in place; consumed slots are reset to `None`.
  queue : Array[SpanData?]
  mut head : Int32
  mut count : Int32
  mut last_flush_time_millis : UInt64
  mut shutdown_called : Bool
  // Guards the drain sequence against a reentrant `shutdown` from an exporter.
  mut draining : Bool
  // Whether the active drain was requested by a provider shutdown. A
  // provider-owned drain leaves deferred shutdowns to the provider's later
  // shutdown pass; a direct drain completes them when the drain ends.
  mut provider_owned_drain : Bool
  // Guards `force_flush` against reentry from an exporter. The outer request
  // owns the queue and the exporter's force-flush hook.
  mut flushing : Bool
  // A shutdown requested while an exporter callback owns the queue. The
  // outermost callback closes the exporter after its in-flight export call
  // returns.
  mut shutdown_pending : Bool
  // Whether the underlying exporter has been closed. A direct shutdown can
  // defer the close until a provider completion has drained sibling
  // processors that share the exporter.
  mut exporter_closed : Bool
  mut finishing_shutdown_completions : Bool
  // Number of `export_spans` calls currently on the stack. An exporter may
  // end a span from `export_spans`, which recursively flushes the queue.
  mut export_depth : Int32
  mut dropped_spans : UInt64
  mut export_failures : UInt64
  // Set by provider shutdowns that arrived while this processor was already
  // draining directly; run once the outer drain has finished. Multiple
  // providers may share this processor and defer their shutdowns together.
  shutdown_completions : Array[() -> Unit]
}

// Create a batch processor. Defaults: queue size 2048, batch size 512,
// flush interval 5000ms.

///|
pub fn BatchSpanProcessor::new(
  exporter : &SpanExporter,
  max_queue_size? : Int32,
  max_export_batch_size? : Int32,
  flush_interval_millis? : Int32,
) -> BatchSpanProcessor {
  let config = BatchConfig::new(
    max_queue_size?,
    max_export_batch_size?,
    flush_interval_millis?,
  )
  {
    exporter,
    max_queue_size: config.max_queue_size,
    max_export_batch_size: config.max_export_batch_size,
    flush_interval_millis: config.flush_interval_millis,
    queue: [],
    head: 0,
    count: 0,
    last_flush_time_millis: @env.now(),
    shutdown_called: false,
    draining: false,
    provider_owned_drain: false,
    flushing: false,
    shutdown_pending: false,
    exporter_closed: false,
    finishing_shutdown_completions: false,
    export_depth: 0,
    dropped_spans: 0,
    export_failures: 0,
    shutdown_completions: [],
  }
}

// Create a batch processor with an explicit `BatchConfig`.

///|
pub fn BatchSpanProcessor::with_config(
  exporter : &SpanExporter,
  config : BatchConfig,
) -> BatchSpanProcessor {
  // `new` applies the same normalization as `BatchConfig::new`, so a config
  // assembled directly from the public fields is handled like one built by
  // the constructor.
  BatchSpanProcessor::new(
    exporter,
    max_queue_size=config.max_queue_size,
    max_export_batch_size=config.max_export_batch_size,
    flush_interval_millis=config.flush_interval_millis,
  )
}

// Create a batch processor configured from the standard
// `OTEL_BSP_*` environment variables; see `BatchConfig::from_env`.

///|
pub fn BatchSpanProcessor::from_env(
  exporter : &SpanExporter,
) -> BatchSpanProcessor {
  BatchSpanProcessor::with_config(exporter, BatchConfig::from_env())
}

// Number of spans currently buffered.

///|
pub fn BatchSpanProcessor::queue_size(self : BatchSpanProcessor) -> Int32 {
  self.count
}

// The scheduled flush interval in milliseconds (0 disables timed flushes).

///|
pub fn BatchSpanProcessor::flush_interval_millis(
  self : BatchSpanProcessor,
) -> Int32 {
  self.flush_interval_millis
}

// Whether `shutdown` has been called.

///|
fn BatchSpanProcessor::shutdown_started(self : BatchSpanProcessor) -> Bool {
  self.shutdown_called || self.shutdown_pending
}

///|
pub fn BatchSpanProcessor::is_shutdown(self : BatchSpanProcessor) -> Bool {
  self.shutdown_started()
}

// Number of spans discarded because the queue was full.

///|
pub fn BatchSpanProcessor::dropped_spans(self : BatchSpanProcessor) -> UInt64 {
  self.dropped_spans
}

// Number of export attempts that failed. Failures are not retried; a non-zero
// value lets callers react (for example by logging or backing off).

///|
pub fn BatchSpanProcessor::export_failures(self : BatchSpanProcessor) -> UInt64 {
  self.export_failures
}

// Wrap a ring-buffer index that has advanced past the end at most once.

///|
fn wrap_ring_index(index : Int32, capacity : Int32) -> Int32 {
  if index >= capacity {
    index - capacity
  } else {
    index
  }
}

// Append a span, overwriting the oldest buffered span when the queue is full.

///|
fn BatchSpanProcessor::push_span(
  self : BatchSpanProcessor,
  data : SpanData,
) -> Unit {
  let capacity = self.max_queue_size
  if self.count >= capacity {
    self.queue.unsafe_set(self.head, Some(data))
    self.head = wrap_ring_index(self.head + 1, capacity)
    self.dropped_spans = self.dropped_spans + 1
    return
  }
  let index = wrap_ring_index(self.head + self.count, capacity)
  if index >= self.queue.length() {
    self.queue.push(Some(data))
  } else {
    self.queue.unsafe_set(index, Some(data))
  }
  self.count = self.count + 1
}

// Export up to `max_export_batch_size` spans from the front of the queue.

///|
pub fn BatchSpanProcessor::flush_batch(self : BatchSpanProcessor) -> Unit {
  // A shut-down processor is a sink that no longer exports, like `tick` and
  // `on_end`. `shutdown` drains the queue with the internal `flush_batch_at`
  // before closing the exporter. A nested request from an exporter callback or
  // while a flush or drain owns the queue must not reenter the exporter.
  if self.shutdown_started() ||
    self.draining ||
    self.flushing ||
    self.export_depth > 0 {
    return
  }
  self.flush_batch_at(@env.now())
}

// Export up to `max_export_batch_size` spans from the front of the queue,
// stamping the flush with `now`.

///|
fn BatchSpanProcessor::flush_batch_at(
  self : BatchSpanProcessor,
  now : UInt64,
) -> Unit {
  let available = self.count
  if available == 0 {
    return
  }
  let n = if available < self.max_export_batch_size {
    available
  } else {
    self.max_export_batch_size
  }
  let capacity = self.max_queue_size
  let queue = self.queue
  let batch : Array[SpanData] = Array::unsafe_make_uninit(n)
  let mut index = self.head
  let mut i = 0
  while i < n {
    match queue.unsafe_get(index) {
      Some(data) => batch.unsafe_set(i, data)
      // Every slot in the live range must hold a span; fail loudly instead of
      // leaving an uninitialized element in the exported batch.
      None =>
        abort(
          "BatchSpanProcessor queue invariant violated: empty slot in live range",
        )
    }
    queue.unsafe_set(index, None)
    index = wrap_ring_index(index + 1, capacity)
    i = i + 1
  }
  self.head = index
  self.count = available - n
  self.last_flush_time_millis = now
  self.export_depth = self.export_depth + 1
  let result = self.exporter.export_spans(batch)
  self.export_depth = self.export_depth - 1
  match result {
    ExportSuccess => ()
    ExportFailure(_) => self.export_failures = self.export_failures + 1
  }
  self.finish_pending_shutdown()
}

// Close the exporter after an in-flight export returns when no outer flush or
// drain owns the queue. A forced flush closes after clearing its own guard; a
// direct drain leaves the close to the provider's later shutdown pass.

///|
fn BatchSpanProcessor::finish_pending_shutdown(
  self : BatchSpanProcessor,
) -> Unit {
  if self.export_depth != 0 ||
    self.flushing ||
    self.draining ||
    self.finishing_shutdown_completions {
    return
  }
  if self.shutdown_pending && !self.shutdown_called {
    self.shutdown_pending = false
    self.shutdown()
  } else if self.shutdown_completions.length() > 0 {
    self.run_shutdown_completions()
  }
}

// Whether the scheduled flush interval has elapsed at `now`.

///|
fn BatchSpanProcessor::flush_interval_elapsed(
  self : BatchSpanProcessor,
  now : UInt64,
) -> Bool {
  now >= self.last_flush_time_millis &&
  now - self.last_flush_time_millis >= self.flush_interval_millis.to_uint64()
}

// Export the queue in batches until it is empty.

///|
fn BatchSpanProcessor::drain_queue(
  self : BatchSpanProcessor,
  now : UInt64,
) -> Unit {
  while self.count > 0 {
    self.flush_batch_at(now)
  }
}

// Export the queue when the scheduled flush interval has elapsed. Timed
// flushing is disabled when `flush_interval_millis` is zero.

///|
fn BatchSpanProcessor::flush_if_interval_elapsed(
  self : BatchSpanProcessor,
) -> Unit {
  if self.flush_interval_millis > 0 {
    let now = @env.now()
    if self.flush_interval_elapsed(now) {
      self.flush_batch_at(now)
    }
  }
}

// Export the queue when the scheduled flush interval has elapsed. This is a
// no-op when the queue is empty or the interval has not elapsed, so it is safe
// to call from a periodic loop.

///|
pub fn BatchSpanProcessor::tick(self : BatchSpanProcessor) -> Unit {
  if self.shutdown_started() ||
    self.draining ||
    self.flushing ||
    self.export_depth > 0 ||
    self.count == 0 {
    return
  }
  self.flush_if_interval_elapsed()
}

///|
pub impl SpanProcessor for BatchSpanProcessor with fn on_start(self, _span) {
  let _ = self
}

///|
pub impl SpanProcessor for BatchSpanProcessor with fn on_end(self, data) {
  if self.shutdown_started() {
    return
  }
  if !data.span_context.is_sampled() {
    return
  }
  self.push_span(data)
  if self.draining || self.flushing || self.export_depth > 0 {
    return
  }
  if self.count >= self.max_export_batch_size {
    self.flush_batch_at(@env.now())
  } else {
    self.flush_if_interval_elapsed()
  }
}

///|
pub impl SpanProcessor for BatchSpanProcessor with fn force_flush(self) {
  // `force_flush` after shutdown is a no-op: `shutdown` has already drained
  // the queue and closed the exporter, so exporting again would either use a
  // closed exporter or re-enter the shutdown drain. A request made while
  // another drain or flush owns the queue is also a no-op: the outer request
  // completes the queue and the exporter's force-flush hook exactly once.
  // `export_depth` covers an `on_end` export already on the stack, which does
  // not set `flushing` because exporters may recursively end spans.
  if self.shutdown_started() ||
    self.draining ||
    self.flushing ||
    self.export_depth > 0 {
    return
  }
  self.flushing = true
  if self.count > 0 {
    self.drain_queue(@env.now())
  }
  // A callback from `export_spans` may have requested shutdown. Do not call
  // the exporter's force-flush hook, and close the exporter only after the
  // in-flight export call has returned.
  if !self.shutdown_called &&
    !self.shutdown_pending &&
    self.shutdown_completions.length() == 0 {
    // The queue is empty now, but the exporter may still hold work internally.
    self.exporter.force_flush()
    // The hook may end spans while `flushing` defers their normal export.
    // Drain them here without invoking the exporter's hook a second time.
    if !self.shutdown_started() && self.count > 0 {
      self.drain_queue(@env.now())
    }
  }
  self.flushing = false
  self.finish_pending_shutdown()
}

///|
fn BatchSpanProcessor::run_shutdown_completions(
  self : BatchSpanProcessor,
) -> Unit {
  if self.shutdown_completions.length() == 0 {
    return
  }
  // Keep this processor marked as draining while deferred provider shutdowns
  // run. Each provider drains its own processors before re-registering its
  // shutdown here, so no provider can close a shared exporter before another
  // deferred provider has had a chance to drain its processors.
  let completions = self.shutdown_completions.copy()
  self.shutdown_completions.clear()
  let draining = self.draining
  let provider_owned_drain = self.provider_owned_drain
  self.draining = true
  for completion in completions {
    completion()
  }
  self.draining = draining
  self.provider_owned_drain = provider_owned_drain
  // The re-registered shutdowns now run with the drain guard cleared so they
  // can actually finish instead of deferring again.
  if self.shutdown_completions.length() > 0 {
    let deferred = self.shutdown_completions.copy()
    self.shutdown_completions.clear()
    let finishing = self.finishing_shutdown_completions
    self.finishing_shutdown_completions = true
    begin_shutdown_completion_round()
    for completion in deferred {
      completion()
    }
    self.finishing_shutdown_completions = finishing
    end_shutdown_completion_round()
  }
  // A direct shutdown request may have arrived while the processor was marked
  // draining for the completion round. Finish it now that all providers have
  // had a chance to drain their processors.
  if self.shutdown_called {
    if !self.draining &&
      !self.flushing &&
      !self.finishing_shutdown_completions &&
      self.export_depth == 0 {
      self.shutdown_exporter()
    }
  } else if self.shutdown_pending &&
    !self.draining &&
    !self.flushing &&
    !self.finishing_shutdown_completions &&
    self.export_depth == 0 {
    self.shutdown_pending = false
    self.shutdown()
  }
}

///|
fn BatchSpanProcessor::drain_before_shutdown_impl(
  self : BatchSpanProcessor,
  provider_owned : Bool,
) -> Unit {
  // An exporter may call `shutdown` reentrantly while draining. Let the outer
  // drain finish so the exporter is not closed before the provider has drained
  // the remaining processors that may share it. A provider-owned drain leaves
  // the close to the provider's later shutdown pass; a direct drain completes
  // the deferred shutdown once the outer drain ends.
  if self.shutdown_called || self.draining {
    if provider_owned && self.draining && !self.shutdown_called {
      self.provider_owned_drain = true
    }
    return
  }
  if self.flushing || self.export_depth > 0 {
    return
  }
  let started_by_provider = provider_owned
  self.draining = true
  self.provider_owned_drain = provider_owned
  if self.count > 0 {
    self.drain_queue(@env.now())
  }
  // A provider shutdown may have arrived while this direct drain owned the
  // queue. It installed a completion callback because it could not close the
  // processor (or a shared exporter) until the drain finished. Run it now,
  // after clearing the drain guard, so the rest of the provider's processors
  // are still shut down exactly once. When a provider owns this drain, it
  // must first drain its other processors before any completion can close a
  // shared exporter.
  self.draining = false
  let provider_owned_now = self.provider_owned_drain
  self.provider_owned_drain = false
  if started_by_provider {
    return
  }
  if !provider_owned_now && self.shutdown_pending {
    self.shutdown()
  } else {
    self.run_shutdown_completions()
  }
}

///|
pub impl SpanProcessor for BatchSpanProcessor with fn drain_before_shutdown(
  self,
) {
  self.drain_before_shutdown_impl(false)
}

///|
pub impl SpanProcessor for BatchSpanProcessor with fn drain_before_shutdown_from_provider(
  self,
) {
  self.drain_before_shutdown_impl(true)
}

///|
pub impl SpanProcessor for BatchSpanProcessor with fn is_draining(self) {
  self.draining
}

///|
pub impl SpanProcessor for BatchSpanProcessor with fn is_exporting(self) {
  self.flushing || self.export_depth > 0
}

///|
pub impl SpanProcessor for BatchSpanProcessor with fn set_shutdown_completion(
  self,
  completion,
) {
  self.shutdown_completions.push(completion)
}

///|
fn BatchSpanProcessor::shutdown_exporter(self : BatchSpanProcessor) -> Unit {
  if !self.exporter_closed {
    self.exporter_closed = true
    self.exporter.shutdown()
  }
}

///|
pub impl SpanProcessor for BatchSpanProcessor with fn shutdown(self) {
  if self.shutdown_called {
    if !self.draining &&
      !self.flushing &&
      !self.finishing_shutdown_completions &&
      self.export_depth == 0 {
      self.shutdown_exporter()
    }
    return
  }
  if self.draining || self.finishing_shutdown_completions {
    // A drain is in progress (and may have triggered this call through the
    // exporter). The outer drain owns the queue and will close the exporter.
    // A direct drain runs the deferred shutdown when it finishes; a
    // provider-owned drain leaves the close to the provider's shutdown pass.
    self.shutdown_pending = true
    return
  }
  if self.flushing || self.export_depth > 0 {
    // An export call is still on the stack. The outer flush or export owns
    // the queue and will close the exporter after the call returns.
    self.shutdown_pending = true
    return
  }
  self.shutdown_pending = false
  // Mark the processor shut down before draining. An exporter may call back
  // into `shutdown` from `export_spans`; the reentrant call must not drain
  // the queue again or shut the exporter down a second time. Keep `draining`
  // set for the whole sequence so a provider shutdown triggered by the
  // exporter can see that this processor still owns the queue.
  self.shutdown_called = true
  self.draining = true
  defer {
    self.draining = false
  }
  if self.count > 0 {
    self.drain_queue(@env.now())
  }
  self.draining = false
  // A provider shutdown that arrived during an in-flight export deferred
  // draining its other processors until the export callback returned. Let it
  // finish before closing an exporter those processors may share.
  if self.shutdown_completions.length() > 0 {
    self.run_shutdown_completions()
  }
  self.shutdown_exporter()
  self.run_shutdown_completions()
}

///|
pub extend BatchSpanProcessor with SpanProcessor::{
  on_end,
  on_ending,
  on_start,
  force_flush,
  drain_before_shutdown,
  drain_before_shutdown_from_provider,
  is_draining,
  is_exporting,
  set_shutdown_completion,
  shutdown,
}
