// A direct shutdown requested while deferred batch completions run must not be
// lost, and spans ended from such a callback must be drained before the
// exporter closes.

///|
struct BatchPendingCompletionExporter {
  exports : Ref[Int32]
  flushes : Ref[Int32]
  shutdowns : Ref[Int32]
}

///|
pub impl @sdk.SpanExporter for BatchPendingCompletionExporter with fn export_spans(
  self,
  spans,
) {
  let _ = spans
  self.exports.val = self.exports.val + 1
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for BatchPendingCompletionExporter with fn force_flush(
  self,
) {
  self.flushes.val = self.flushes.val + 1
}

///|
pub impl @sdk.SpanExporter for BatchPendingCompletionExporter with fn shutdown(
  self,
) {
  self.shutdowns.val = self.shutdowns.val + 1
}

///|
test "batch completion round honors a pending shutdown and drains spans" {
  let exporter : BatchPendingCompletionExporter = {
    exports: Ref(0),
    flushes: Ref(0),
    shutdowns: Ref(0),
  }
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=10,
    max_export_batch_size=10,
    flush_interval_millis=1000000,
  )
  processor.set_shutdown_completion(() => {
    processor.on_end(probe_span("during-completion"))
    processor.shutdown()
  })
  processor.force_flush()
  assert_eq(processor.queue_size(), 0)
  assert_eq(exporter.exports.val, 1)
  assert_eq(exporter.flushes.val, 0)
  assert_eq(exporter.shutdowns.val, 1)
  assert_true(processor.is_shutdown())
  processor.shutdown()
  assert_eq(exporter.shutdowns.val, 1)
}
