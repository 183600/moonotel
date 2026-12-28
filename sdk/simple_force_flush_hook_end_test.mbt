///|
struct SimpleHookOnEndExporter {
  processor : Ref[&@sdk.SpanProcessor?]
  batches : Ref[Array[String]]
  flushes : Ref[Int32]
  armed : Ref[Bool]
  reentered : Ref[Bool]
  mut in_flush : Bool
}

///|
pub impl @sdk.SpanExporter for SimpleHookOnEndExporter with fn export_spans(
  self,
  spans,
) {
  if self.in_flush {
    self.reentered.val = true
  }
  for data in spans {
    self.batches.val.push(data.name)
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for SimpleHookOnEndExporter with fn force_flush(
  self,
) {
  self.flushes.val = self.flushes.val + 1
  self.in_flush = true
  if self.armed.val {
    self.armed.val = false
    match self.processor.val {
      Some(processor) => processor.on_end(probe_span("hook-ended"))
      None => ()
    }
  }
  self.in_flush = false
}

///|
pub impl @sdk.SpanExporter for SimpleHookOnEndExporter with fn shutdown(
  self,
) {
  let _ = self
}

///|
test "simple_force_flush_hook_does_not_reenter_export_spans" {
  let exporter : SimpleHookOnEndExporter = {
    processor: Ref(None),
    batches: Ref([]),
    flushes: Ref(0),
    armed: Ref(true),
    reentered: Ref(false),
    in_flush: false,
  }
  let processor = @sdk.SimpleSpanProcessor::new(exporter)
  exporter.processor.val = Some(processor)
  processor.force_flush()
  assert_false(exporter.reentered.val)
  assert_eq(exporter.flushes.val, 1)
  assert_eq(exporter.batches.val, ["hook-ended"])
}
