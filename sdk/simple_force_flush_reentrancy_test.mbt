// An exporter's force-flush hook may call back into the simple processor that
// invoked it. The SDK's reentrancy contract lets only the outer force flush
// run, so the nested request must not invoke the hook again.

///|
struct ReentrantSimpleFlushExporter {
  processor : Ref[&@sdk.SpanProcessor?]
  flushes : Ref[Int32]
  callback_enabled : Ref[Bool]
}

///|
pub impl @sdk.SpanExporter for ReentrantSimpleFlushExporter with fn export_spans(
  self,
  spans,
) {
  let _ = self
  let _ = spans
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ReentrantSimpleFlushExporter with fn force_flush(
  self,
) {
  self.flushes.val = self.flushes.val + 1
  if self.callback_enabled.val {
    self.callback_enabled.val = false
    match self.processor.val {
      Some(processor) => processor.force_flush()
      None => ()
    }
  }
}

///|
pub impl @sdk.SpanExporter for ReentrantSimpleFlushExporter with fn shutdown(
  self,
) {
  let _ = self
}

///|
test "simple_force_flush_is_not_reentered_from_the_exporter_hook" {
  let exporter : ReentrantSimpleFlushExporter = {
    processor: Ref(None),
    flushes: Ref(0),
    callback_enabled: Ref(true),
  }
  let processor = @sdk.SimpleSpanProcessor::new(exporter)
  exporter.processor.val = Some(processor)
  processor.force_flush()
  assert_eq(exporter.flushes.val, 1)
}
