// Span processors and exporters.
//
// A SpanProcessor is notified when spans start and end. The SimpleSpanProcessor
// exports each span immediately; the BatchSpanProcessor buffers spans and
// exports them in batches.

// Result of an export attempt.

///|
#derive(Eq, @debug.Debug)
pub(all) enum ExportResult {
  ExportSuccess
  ExportFailure(String)
}

// Whether an export result represents success.

///|
pub fn ExportResult::is_success(self : ExportResult) -> Bool {
  match self {
    ExportSuccess => true
    ExportFailure(_) => false
  }
}

// Sink that receives finished spans.

///|
pub(open) trait SpanExporter {
  fn export_spans(Self, Array[SpanData]) -> ExportResult
  // Export a single span. The default wraps it in a one-element batch.
  fn export_span(Self, SpanData) -> ExportResult = _
  // Request that work already handed to the exporter be finished. Exporters
  // without internal buffers use the default no-op; the built-in processors
  // call this after draining their queues.
  fn force_flush(Self) -> Unit = _
  fn shutdown(Self) -> Unit
}

///|
impl SpanExporter with fn export_span(self, data) {
  self.export_spans([data])
}

///|
impl SpanExporter with fn force_flush(self) {
  let _ = self
}

// Hook invoked as spans start and end.

///|
pub(open) trait SpanProcessor {
  fn on_start(Self, SpanSdk) -> Unit
  // Called synchronously from `SpanSdk::end` after the end timestamp is set
  // but before the span is frozen. The span still accepts attributes, events,
  // links, name and status changes. Every OnEnding callback runs before any
  // OnEnd callback. The default does nothing.
  fn on_ending(Self, SpanSdk) -> Unit = _
  fn on_end(Self, SpanData) -> Unit
  fn force_flush(Self) -> Unit
  // Drain buffered spans without shutting the exporter down. The provider
  // calls this for every processor before shutting any of them down, so
  // processors that share an exporter cannot lose queued spans because an
  // earlier shutdown closed that exporter. The default is a no-op.
  fn drain_before_shutdown(Self) -> Unit = _
  // Provider-facing drain hook. Built-in processors use it to defer reentrant
  // shutdown requests until the provider finishes draining every sibling
  // processor. The default forwards to `drain_before_shutdown`.
  fn drain_before_shutdown_from_provider(Self) -> Unit = _
  // Whether this processor is currently draining its own queue. A provider
  // shutdown invoked from inside that drain must not close a shared exporter
  // while the outer drain still has spans to send. The default is false.
  fn is_draining(Self) -> Bool = _
  // Whether an exporter or flush callback is currently on the stack outside a
  // drain. A provider shutdown invoked from that callback must wait until the
  // callback returns before draining or closing any processor. The default is
  // false.
  fn is_exporting(Self) -> Bool = _
  // Register a callback that the processor runs after its own direct shutdown
  // drain completes. A provider shutdown that arrives while the processor is
  // draining cannot close the remaining processors yet; it installs this
  // callback so the provider can finish the shutdown as soon as the outer
  // drain is done. The default ignores the callback.
  fn set_shutdown_completion(Self, () -> Unit) -> Unit = _
  fn shutdown(Self) -> Unit
}

///|
impl SpanProcessor with fn on_ending(self, span) {
  let _ = self
  let _ = span
}

///|
impl SpanProcessor with fn is_draining(self) {
  let _ = self
  false
}

///|
impl SpanProcessor with fn is_exporting(self) {
  let _ = self
  false
}

///|
impl SpanProcessor with fn set_shutdown_completion(self, completion) {
  let _ = self
  let _ = completion
}

///|
impl SpanProcessor with fn drain_before_shutdown(self) {
  let _ = self
}

///|
impl SpanProcessor with fn drain_before_shutdown_from_provider(self) {
  self.drain_before_shutdown()
}

///|
pub extend ExportResult with Eq::{not_equal, equal}

///|
pub extend ExportResult with @debug.Debug::{to_repr}
