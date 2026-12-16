///|
fn wait_for_batch_reentry_millis(millis : UInt64) -> Unit {
  let start = @env.now()
  while @env.now() - start < millis {

  }
}

///|
struct ReentrantTickExporter {
  processor : Ref[@sdk.BatchSpanProcessor?]
  batches : Ref[Array[String]]
  armed : Ref[Bool]
  mut active_exports : Int32
  mut max_active_exports : Int32
}

///|
pub impl @sdk.SpanExporter for ReentrantTickExporter with fn export_spans(
  self,
  spans,
) {
  self.active_exports = self.active_exports + 1
  if self.active_exports > self.max_active_exports {
    self.max_active_exports = self.active_exports
  }
  for data in spans {
    self.batches.val.push(data.name)
  }
  if self.armed.val {
    self.armed.val = false
    match self.processor.val {
      Some(processor) => {
        processor.on_end(probe_span("nested"))
        wait_for_batch_reentry_millis(5)
        processor.tick()
      }
      None => ()
    }
  }
  self.active_exports = self.active_exports - 1
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ReentrantTickExporter with fn shutdown(self) {
  let _ = self
}

///|
test "tick does not reenter an active export" {
  let exporter : ReentrantTickExporter = {
    processor: Ref(None),
    batches: Ref([]),
    armed: Ref(true),
    active_exports: 0,
    max_active_exports: 0,
  }
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=2,
    flush_interval_millis=1,
  )
  exporter.processor.val = Some(processor)
  processor.on_end(probe_span("outer-0"))
  processor.on_end(probe_span("outer-1"))
  assert_eq(exporter.max_active_exports, 1)
  assert_eq(exporter.batches.val, ["outer-0", "outer-1"])
  assert_eq(processor.queue_size(), 1)
  processor.tick()
  assert_eq(exporter.max_active_exports, 1)
  assert_eq(exporter.batches.val, ["outer-0", "outer-1", "nested"])
  assert_eq(processor.queue_size(), 0)
}

///|
struct ReentrantOnEndExporter {
  processor : Ref[@sdk.BatchSpanProcessor?]
  batches : Ref[Array[String]]
  armed : Ref[Bool]
  mut active_exports : Int32
  mut max_active_exports : Int32
}

///|
pub impl @sdk.SpanExporter for ReentrantOnEndExporter with fn export_spans(
  self,
  spans,
) {
  self.active_exports = self.active_exports + 1
  if self.active_exports > self.max_active_exports {
    self.max_active_exports = self.active_exports
  }
  for data in spans {
    self.batches.val.push(data.name)
  }
  if self.armed.val {
    self.armed.val = false
    match self.processor.val {
      Some(processor) => processor.on_end(probe_span("nested"))
      None => ()
    }
  }
  self.active_exports = self.active_exports - 1
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ReentrantOnEndExporter with fn shutdown(self) {
  let _ = self
}

///|
test "on_end does not reenter an active export with a full batch" {
  let exporter : ReentrantOnEndExporter = {
    processor: Ref(None),
    batches: Ref([]),
    armed: Ref(true),
    active_exports: 0,
    max_active_exports: 0,
  }
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=4,
    max_export_batch_size=1,
    flush_interval_millis=0,
  )
  exporter.processor.val = Some(processor)
  processor.on_end(probe_span("outer"))
  assert_eq(exporter.max_active_exports, 1)
  assert_eq(exporter.batches.val, ["outer"])
  assert_eq(processor.queue_size(), 1)
  processor.flush_batch()
  assert_eq(exporter.max_active_exports, 1)
  assert_eq(exporter.batches.val, ["outer", "nested"])
  assert_eq(processor.queue_size(), 0)
}
