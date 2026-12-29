// A SpanProcessor that exports every finished sampled span immediately.
// Suitable for tests, demos and low-throughput services.

///|
pub struct SimpleSpanProcessor {
  exporter : &SpanExporter
  mut shutdown_called : Bool
  // Guards `force_flush` against reentry from the exporter's hook. The outer
  // request owns the hook call.
  mut flushing : Bool
  // Number of exporter callbacks currently on the stack. An exporter may end
  // a span from `export_span`, which recursively calls back into `on_end`.
  mut export_depth : Int32
  // A shutdown requested while an exporter callback is still running. The
  // outermost callback closes the exporter after it returns.
  mut shutdown_pending : Bool
  // Set while deferred provider shutdown completions are running. Providers
  // observe this through `is_draining` and drain all their processors before
  // any provider closes a shared exporter.
  mut completing_shutdowns : Bool
  mut finishing_shutdown_completions : Bool
  // Deferred provider shutdowns waiting for an in-flight callback to return.
  shutdown_completions : Array[() -> Unit]
  pending_exports : Array[SpanData]
  mut export_failures : UInt64
}

// Create a processor that forwards each finished span to `exporter`.

///|
pub fn SimpleSpanProcessor::new(
  exporter : &SpanExporter,
) -> SimpleSpanProcessor {
  {
    exporter,
    shutdown_called: false,
    flushing: false,
    export_depth: 0,
    shutdown_pending: false,
    completing_shutdowns: false,
    finishing_shutdown_completions: false,
    shutdown_completions: [],
    pending_exports: [],
    export_failures: 0,
  }
}

// Whether `shutdown` has been called.

///|
fn SimpleSpanProcessor::shutdown_started(self : SimpleSpanProcessor) -> Bool {
  self.shutdown_called || self.shutdown_pending
}

///|
pub fn SimpleSpanProcessor::is_shutdown(self : SimpleSpanProcessor) -> Bool {
  self.shutdown_started()
}

// Number of export attempts that failed.

///|
pub fn SimpleSpanProcessor::export_failures(
  self : SimpleSpanProcessor,
) -> UInt64 {
  self.export_failures
}

///|
pub impl SpanProcessor for SimpleSpanProcessor with fn on_start(self, _span) {
  let _ = self
}

///|
fn SimpleSpanProcessor::export_span_data(
  self : SimpleSpanProcessor,
  data : SpanData,
) -> Unit {
  self.export_depth = self.export_depth + 1
  let result = self.exporter.export_span(data)
  self.export_depth = self.export_depth - 1
  match result {
    ExportSuccess => ()
    ExportFailure(_) => self.export_failures = self.export_failures + 1
  }
  self.finish_pending_shutdown()
}

///|
pub impl SpanProcessor for SimpleSpanProcessor with fn on_end(self, data) {
  if self.shutdown_started() || !data.span_context.is_sampled() {
    return
  }
  if self.flushing {
    self.pending_exports.push(data)
    return
  }
  self.export_span_data(data)
}

///|
fn SimpleSpanProcessor::run_shutdown_completions(
  self : SimpleSpanProcessor,
) -> Unit {
  if self.shutdown_completions.length() == 0 {
    return
  }
  // Keep the processor marked as draining while the first round of deferred
  // provider shutdowns runs. Each provider drains its own processors and then
  // re-registers its shutdown instead of closing a shared exporter while
  // another provider still has processors to drain.
  let completions = self.shutdown_completions.copy()
  self.shutdown_completions.clear()
  self.completing_shutdowns = true
  for completion in completions {
    completion()
  }
  self.completing_shutdowns = false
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
  if self.shutdown_pending &&
    !self.shutdown_called &&
    !self.flushing &&
    !self.finishing_shutdown_completions &&
    self.export_depth == 0 {
    self.shutdown_pending = false
    self.shutdown()
  }
}

///|
fn SimpleSpanProcessor::finish_pending_shutdown(
  self : SimpleSpanProcessor,
) -> Unit {
  if self.export_depth != 0 ||
    self.flushing ||
    self.completing_shutdowns ||
    self.finishing_shutdown_completions {
    return
  }
  if self.shutdown_completions.length() > 0 {
    self.run_shutdown_completions()
  } else if self.shutdown_pending && !self.shutdown_called {
    self.shutdown_pending = false
    self.shutdown()
  }
}

///|
pub impl SpanProcessor for SimpleSpanProcessor with fn force_flush(self) {
  // ForceFlush after shutdown is not allowed; the exporter is already closed.
  // A request made while the exporter's hook is running is a no-op so that a
  // hook that calls back into this processor cannot recurse. The same applies
  // while an export callback is still on the stack: calling the exporter's
  // force-flush hook from inside `export_spans` would reenter the exporter.
  if self.shutdown_started() ||
    self.flushing ||
    self.completing_shutdowns ||
    self.finishing_shutdown_completions ||
    self.export_depth > 0 {
    return
  }
  self.flushing = true
  if self.shutdown_completions.length() == 0 {
    self.exporter.force_flush()
  }
  while self.pending_exports.length() > 0 {
    let pending = self.pending_exports.copy()
    self.pending_exports.clear()
    for data in pending {
      self.export_span_data(data)
    }
  }
  self.flushing = false
  self.finish_pending_shutdown()
}

///|
pub impl SpanProcessor for SimpleSpanProcessor with fn shutdown(self) {
  if self.shutdown_called {
    return
  }
  if self.flushing ||
    self.completing_shutdowns ||
    self.finishing_shutdown_completions ||
    self.export_depth > 0 {
    // An exporter callback is still on the stack. The outermost callback owns
    // the exporter and closes it after the callback returns.
    self.shutdown_pending = true
    return
  }
  self.shutdown_pending = false
  self.shutdown_called = true
  self.run_shutdown_completions()
  self.exporter.shutdown()
  self.run_shutdown_completions()
}

///|
pub impl SpanProcessor for SimpleSpanProcessor with fn is_draining(self) {
  self.completing_shutdowns
}

///|
pub impl SpanProcessor for SimpleSpanProcessor with fn is_exporting(self) {
  self.flushing || self.export_depth > 0
}

///|
pub impl SpanProcessor for SimpleSpanProcessor with fn set_shutdown_completion(
  self,
  completion,
) {
  self.shutdown_completions.push(completion)
}

///|
pub extend SimpleSpanProcessor with SpanProcessor::{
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
