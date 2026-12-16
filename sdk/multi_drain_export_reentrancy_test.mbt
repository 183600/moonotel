///|
struct MultiDrainReentryExporter {
  multi : Ref[@sdk.MultiSpanProcessor?]
  processor : Ref[@sdk.BatchSpanProcessor?]
  batches : Ref[Array[String]]
  armed : Ref[Bool]
}

///|
pub impl @sdk.SpanExporter for MultiDrainReentryExporter with fn export_spans(
  self,
  spans,
) {
  for data in spans {
    self.batches.val.push(data.name)
  }
  if self.armed.val {
    self.armed.val = false
    match self.processor.val {
      Some(processor) => processor.on_end(probe_span("nested"))
      None => ()
    }
    match self.multi.val {
      Some(multi) => multi.drain_before_shutdown()
      None => ()
    }
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for MultiDrainReentryExporter with fn shutdown(
  self,
) {
  let _ = self
}

///|
test "multi drain during an active child export does not consume the drain" {
  let exporter : MultiDrainReentryExporter = {
    multi: Ref(None),
    processor: Ref(None),
    batches: Ref([]),
    armed: Ref(true),
  }
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=4,
    max_export_batch_size=1,
    flush_interval_millis=0,
  )
  let multi = @sdk.MultiSpanProcessor::new(processors=[processor])
  exporter.multi.val = Some(multi)
  exporter.processor.val = Some(processor)
  processor.on_end(probe_span("outer"))
  assert_eq(exporter.batches.val, ["outer"])
  assert_eq(processor.queue_size(), 1)
  multi.drain_before_shutdown()
  assert_eq(exporter.batches.val, ["outer", "nested"])
  assert_eq(processor.queue_size(), 0)
}
