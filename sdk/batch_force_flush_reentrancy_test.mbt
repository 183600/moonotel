// A force flush reaches a span processor through the provider, so an exporter
// that is called from `export_spans` can request another flush on the same
// batch processor. Per the SDK's reentrancy contract the outer flush owns the
// processor set: the nested request must not drain the remaining queue or call
// the exporter's force-flush hook again.

///|
struct ReentrantForceFlushExporter {
  processor : Ref[&@sdk.SpanProcessor?]
  batches : Ref[Int32]
  flushes : Ref[Int32]
  shutdowns : Ref[Int32]
}

///|
pub impl @sdk.SpanExporter for ReentrantForceFlushExporter with fn export_spans(
  self,
  spans,
) {
  let _ = spans
  self.batches.val = self.batches.val + 1
  match self.processor.val {
    Some(processor) => processor.force_flush()
    None => ()
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ReentrantForceFlushExporter with fn force_flush(
  self,
) {
  self.flushes.val = self.flushes.val + 1
}

///|
pub impl @sdk.SpanExporter for ReentrantForceFlushExporter with fn shutdown(
  self,
) {
  self.shutdowns.val = self.shutdowns.val + 1
}

///|
test "batch_force_flush_is_not_reentered_by_its_exporter" {
  let exporter : ReentrantForceFlushExporter = {
    processor: Ref(None),
    batches: Ref(0),
    flushes: Ref(0),
    shutdowns: Ref(0),
  }
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=4,
    flush_interval_millis=0,
  )
  exporter.processor.val = Some(processor)
  processor.on_end(probe_span("reentrant-0"))
  processor.on_end(probe_span("reentrant-1"))
  assert_eq(processor.queue_size(), 2)
  processor.force_flush()
  assert_eq(processor.queue_size(), 0)
  assert_eq(exporter.batches.val, 1)
  // The exporter's force-flush hook runs once, after the outer flush has
  // drained the whole queue.
  assert_eq(exporter.flushes.val, 1)
  assert_eq(exporter.shutdowns.val, 0)
}

// A shutdown triggered by the exporter while `force_flush` drains the queue
// closes the exporter. The outer flush must not call the closed exporter's
// force-flush hook afterwards.

///|
struct ShutdownDuringForceFlushExporter {
  processor : Ref[&@sdk.SpanProcessor?]
  batches : Ref[Int32]
  flushes : Ref[Int32]
  shutdowns : Ref[Int32]
}

///|
pub impl @sdk.SpanExporter for ShutdownDuringForceFlushExporter with fn export_spans(
  self,
  spans,
) {
  let _ = spans
  self.batches.val = self.batches.val + 1
  match self.processor.val {
    Some(processor) => processor.shutdown()
    None => ()
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ShutdownDuringForceFlushExporter with fn force_flush(
  self,
) {
  self.flushes.val = self.flushes.val + 1
}

///|
pub impl @sdk.SpanExporter for ShutdownDuringForceFlushExporter with fn shutdown(
  self,
) {
  self.shutdowns.val = self.shutdowns.val + 1
}

///|
test "batch_force_flush_does_not_use_an_exporter_closed_mid_drain" {
  let exporter : ShutdownDuringForceFlushExporter = {
    processor: Ref(None),
    batches: Ref(0),
    flushes: Ref(0),
    shutdowns: Ref(0),
  }
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=4,
    max_export_batch_size=4,
    flush_interval_millis=0,
  )
  exporter.processor.val = Some(processor)
  processor.on_end(probe_span("shutdown-mid-flush-0"))
  processor.on_end(probe_span("shutdown-mid-flush-1"))
  assert_eq(processor.queue_size(), 2)
  processor.force_flush()
  assert_true(processor.is_shutdown())
  assert_eq(processor.queue_size(), 0)
  assert_eq(exporter.batches.val, 1)
  assert_eq(exporter.flushes.val, 0)
  assert_eq(exporter.shutdowns.val, 1)
}

// An exporter's force-flush hook may call back into the processor. The outer
// flush must remain the only one to invoke the hook, or the two would recurse.

///|
struct ReentrantForceFlushHookExporter {
  processor : Ref[&@sdk.SpanProcessor?]
  flushes : Ref[Int32]
  callback_enabled : Ref[Bool]
}

///|
pub impl @sdk.SpanExporter for ReentrantForceFlushHookExporter with fn export_spans(
  self,
  spans,
) {
  let _ = self
  let _ = spans
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ReentrantForceFlushHookExporter with fn force_flush(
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
pub impl @sdk.SpanExporter for ReentrantForceFlushHookExporter with fn shutdown(
  self,
) {
  let _ = self
}

///|
test "batch_force_flush_is_not_reentered_from_the_exporter_hook" {
  let exporter : ReentrantForceFlushHookExporter = {
    processor: Ref(None),
    flushes: Ref(0),
    callback_enabled: Ref(true),
  }
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=4,
    max_export_batch_size=4,
    flush_interval_millis=0,
  )
  exporter.processor.val = Some(processor)
  processor.force_flush()
  assert_eq(exporter.flushes.val, 1)
}

// `force_flush` requested from `export_spans` while an `on_end` export owns
// the queue must wait for the outer export to return. Draining here would
// recurse into the exporter, call its force-flush hook while it is still
// exporting, and export a nested batch ahead of the next orderly flush.

///|
struct NestedForceFlushDuringExportExporter {
  processor : Ref[&@sdk.SpanProcessor?]
  batches : Ref[Array[String]]
  flushes : Ref[Int32]
  armed : Ref[Bool]
}

///|
pub impl @sdk.SpanExporter for NestedForceFlushDuringExportExporter with fn export_spans(
  self,
  spans,
) {
  for data in spans {
    self.batches.val.push(data.name)
  }
  if self.armed.val {
    self.armed.val = false
    match self.processor.val {
      Some(processor) => {
        processor.on_end(probe_span("nested"))
        processor.force_flush()
      }
      None => ()
    }
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for NestedForceFlushDuringExportExporter with fn force_flush(
  self,
) {
  self.flushes.val = self.flushes.val + 1
}

///|
pub impl @sdk.SpanExporter for NestedForceFlushDuringExportExporter with fn shutdown(
  self,
) {
  let _ = self
}

///|
test "batch_force_flush_from_export_spans_waits_for_the_outer_export" {
  let exporter : NestedForceFlushDuringExportExporter = {
    processor: Ref(None),
    batches: Ref([]),
    flushes: Ref(0),
    armed: Ref(true),
  }
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=2,
    flush_interval_millis=0,
  )
  exporter.processor.val = Some(processor)
  processor.on_end(probe_span("outer-0"))
  processor.on_end(probe_span("outer-1"))
  // The outer export call owns the queue: the nested span stays buffered and
  // the exporter's force-flush hook is not called from inside `export_spans`.
  assert_eq(exporter.batches.val, ["outer-0", "outer-1"])
  assert_eq(exporter.flushes.val, 0)
  assert_eq(processor.queue_size(), 1)
  processor.force_flush()
  assert_eq(exporter.batches.val, ["outer-0", "outer-1", "nested"])
  assert_eq(exporter.flushes.val, 1)
  assert_eq(processor.queue_size(), 0)
}

// A span ended during the exporter's force-flush hook is buffered while the
// outer flush owns the queue. The outer flush must still drain it before it
// returns without invoking the exporter's force-flush hook a second time.

///|
struct ForceFlushHookOnEndExporter {
  processor : Ref[&@sdk.SpanProcessor?]
  batches : Ref[Array[String]]
  flushes : Ref[Int32]
  armed : Ref[Bool]
}

///|
pub impl @sdk.SpanExporter for ForceFlushHookOnEndExporter with fn export_spans(
  self,
  spans,
) {
  for data in spans {
    self.batches.val.push(data.name)
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ForceFlushHookOnEndExporter with fn force_flush(
  self,
) {
  self.flushes.val = self.flushes.val + 1
  if self.armed.val {
    self.armed.val = false
    match self.processor.val {
      Some(processor) => processor.on_end(probe_span("hook-ended"))
      None => ()
    }
  }
}

///|
pub impl @sdk.SpanExporter for ForceFlushHookOnEndExporter with fn shutdown(
  self,
) {
  let _ = self
}

///|
test "batch_force_flush_drains_spans_ended_by_the_exporter_hook" {
  let exporter : ForceFlushHookOnEndExporter = {
    processor: Ref(None),
    batches: Ref([]),
    flushes: Ref(0),
    armed: Ref(true),
  }
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=4,
    flush_interval_millis=0,
  )
  exporter.processor.val = Some(processor)
  processor.on_end(probe_span("queued"))
  assert_eq(processor.queue_size(), 1)
  processor.force_flush()
  assert_eq(exporter.flushes.val, 1)
  assert_eq(exporter.batches.val, ["queued", "hook-ended"])
  assert_eq(processor.queue_size(), 0)
}
