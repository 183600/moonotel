// A direct shutdown requested while deferred completion callbacks run must not
// be lost, and spans ended from such a callback must not close the exporter
// while the completion round is still active.

///|
struct SimplePendingCompletionExporter {
  exports : Ref[Int32]
  flushes : Ref[Int32]
  shutdowns : Ref[Int32]
}

///|
pub impl @sdk.SpanExporter for SimplePendingCompletionExporter with fn export_spans(
  self,
  spans,
) {
  let _ = spans
  self.exports.val = self.exports.val + 1
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for SimplePendingCompletionExporter with fn force_flush(
  self,
) {
  self.flushes.val = self.flushes.val + 1
}

///|
pub impl @sdk.SpanExporter for SimplePendingCompletionExporter with fn shutdown(
  self,
) {
  self.shutdowns.val = self.shutdowns.val + 1
}

///|
test "simple completion round honors a pending shutdown and nested export" {
  let exporter : SimplePendingCompletionExporter = {
    exports: Ref(0),
    flushes: Ref(0),
    shutdowns: Ref(0),
  }
  let processor = @sdk.SimpleSpanProcessor::new(exporter)
  processor.set_shutdown_completion(() => {
    processor.on_end(probe_span("during-completion"))
    processor.shutdown()
  })
  processor.force_flush()
  assert_eq(exporter.exports.val, 1)
  assert_eq(exporter.flushes.val, 0)
  assert_eq(exporter.shutdowns.val, 1)
  assert_true(processor.is_shutdown())
  processor.shutdown()
  assert_eq(exporter.shutdowns.val, 1)
}
