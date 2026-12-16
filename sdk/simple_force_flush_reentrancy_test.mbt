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

// A force flush requested from `export_spans` while an on-end export still
// owns the exporter must wait for the outer export to return. Calling the
// force-flush hook from inside `export_spans` would reenter the exporter.

///|
struct SimpleFlushDuringExportExporter {
  processor : Ref[&@sdk.SpanProcessor?]
  exports : Ref[Int32]
  flushes : Ref[Int32]
}

///|
pub impl @sdk.SpanExporter for SimpleFlushDuringExportExporter with fn export_spans(
  self,
  spans,
) {
  let _ = spans
  self.exports.val = self.exports.val + 1
  match self.processor.val {
    Some(processor) => processor.force_flush()
    None => ()
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for SimpleFlushDuringExportExporter with fn force_flush(
  self,
) {
  self.flushes.val = self.flushes.val + 1
}

///|
pub impl @sdk.SpanExporter for SimpleFlushDuringExportExporter with fn shutdown(
  self,
) {
  let _ = self
}

///|
test "simple_force_flush_from_export_spans_waits_for_the_outer_export" {
  let exporter : SimpleFlushDuringExportExporter = {
    processor: Ref(None),
    exports: Ref(0),
    flushes: Ref(0),
  }
  let processor = @sdk.SimpleSpanProcessor::new(exporter)
  exporter.processor.val = Some(processor)
  processor.on_end(probe_span("outer"))
  assert_eq(exporter.exports.val, 1)
  assert_eq(exporter.flushes.val, 0)
  processor.force_flush()
  assert_eq(exporter.flushes.val, 1)
}
