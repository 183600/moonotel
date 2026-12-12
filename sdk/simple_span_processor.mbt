// A SpanProcessor that exports every finished sampled span immediately.
// Suitable for tests, demos and low-throughput services.

///|
pub struct SimpleSpanProcessor {
  exporter : &SpanExporter
  mut shutdown_called : Bool
  // Guards `force_flush` against reentry from the exporter's hook. The outer
  // request owns the hook call.
  mut flushing : Bool
  mut export_failures : UInt64
}

// Create a processor that forwards each finished span to `exporter`.

///|
pub fn SimpleSpanProcessor::new(
  exporter : &SpanExporter,
) -> SimpleSpanProcessor {
  { exporter, shutdown_called: false, flushing: false, export_failures: 0, }
}

// Whether `shutdown` has been called.

///|
pub fn SimpleSpanProcessor::is_shutdown(self : SimpleSpanProcessor) -> Bool {
  self.shutdown_called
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
pub impl SpanProcessor for SimpleSpanProcessor with fn on_end(self, data) {
  if !self.shutdown_called && data.span_context.is_sampled() {
    match self.exporter.export_span(data) {
      ExportSuccess => ()
      ExportFailure(_) => self.export_failures = self.export_failures + 1
    }
  }
}

///|
pub impl SpanProcessor for SimpleSpanProcessor with fn force_flush(self) {
  // ForceFlush after shutdown is not allowed; the exporter is already closed.
  // A request made while the exporter's hook is running is a no-op so that a
  // hook that calls back into this processor cannot recurse.
  if self.shutdown_called || self.flushing {
    return
  }
  self.flushing = true
  defer {
    self.flushing = false
  }
  self.exporter.force_flush()
}

///|
pub impl SpanProcessor for SimpleSpanProcessor with fn shutdown(self) {
  if !self.shutdown_called {
    self.shutdown_called = true
    self.exporter.shutdown()
  }
}

///|
pub extend SimpleSpanProcessor with SpanProcessor::{
  on_end,
  on_ending,
  on_start,
  force_flush,
  drain_before_shutdown,
  is_draining,
  set_shutdown_completion,
  shutdown,
}
