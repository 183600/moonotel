// The public `BatchSpanProcessor::flush_batch` entry point exports at most one
// batch and becomes a no-op once the processor has been shut down.

///|
test "flush_batch exports the buffered spans" {
  let exporter = @sdk.InMemorySpanExporter::new()
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=4,
    flush_interval_millis=0,
  )
  let provider = @sdk.TracerProviderSdk::new(service_name="flush-batch")
    .with_span_processor(processor)
    .with_sampler(@sdk.Sampler::always_on())
  let tracer = provider.get_tracer("flush-batch")
  tracer.start_root_span("one").end()
  tracer.start_root_span("two").end()
  assert_eq(processor.queue_size(), 2)
  assert_eq(exporter.span_count(), 0)
  processor.flush_batch()
  assert_eq(processor.queue_size(), 0)
  assert_eq(exporter.span_count(), 2)
  assert_eq(exporter.exported_spans()[0].name, "one")
  assert_eq(exporter.exported_spans()[1].name, "two")
  provider.shutdown()
}

///|
test "flush_batch does not export after shutdown" {
  let exporter = @sdk.InMemorySpanExporter::new()
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=8,
    flush_interval_millis=0,
  )
  processor.shutdown()
  assert_true(processor.is_shutdown())
  processor.flush_batch()
  assert_eq(exporter.span_count(), 0)
  assert_eq(processor.queue_size(), 0)
}

///|
struct ReentrantFlushBatchExporter {
  processor : Ref[@sdk.BatchSpanProcessor?]
  batches : Ref[Array[String]]
  armed : Ref[Bool]
}

///|
pub impl @sdk.SpanExporter for ReentrantFlushBatchExporter with fn export_spans(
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
        processor.flush_batch()
      }
      None => ()
    }
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ReentrantFlushBatchExporter with fn shutdown(
  self,
) {
  let _ = self
}

///|
test "flush_batch does not reenter from an exporter callback" {
  let exporter : ReentrantFlushBatchExporter = {
    processor: Ref(None),
    batches: Ref([]),
    armed: Ref(true),
  }
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=4,
    flush_interval_millis=0,
  )
  exporter.processor.val = Some(processor)
  processor.on_end(probe_span("outer-0"))
  processor.on_end(probe_span("outer-1"))
  processor.on_end(probe_span("outer-2"))
  processor.flush_batch()
  assert_eq(exporter.batches.val, ["outer-0", "outer-1", "outer-2"])
  assert_eq(processor.queue_size(), 1)
  processor.flush_batch()
  assert_eq(exporter.batches.val, ["outer-0", "outer-1", "outer-2", "nested"])
  assert_eq(processor.queue_size(), 0)
}
