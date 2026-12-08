// The stable SDK exporter contract includes ForceFlush. The built-in
// processors must drain their own queues and then forward the request to the
// exporter so that exporters with internal buffers can flush as well.

///|
struct ForceFlushProbeExporter {
  mut exports : Int32
  mut flushes : Int32
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanExporter for ForceFlushProbeExporter with fn export_spans(
  self,
  spans,
) {
  let _ = spans
  self.exports = self.exports + 1
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ForceFlushProbeExporter with fn force_flush(self) {
  self.flushes = self.flushes + 1
}

///|
pub impl @sdk.SpanExporter for ForceFlushProbeExporter with fn shutdown(self) {
  self.shutdowns = self.shutdowns + 1
}

///|
fn force_flush_probe_exporter() -> ForceFlushProbeExporter {
  { exports: 0, flushes: 0, shutdowns: 0, }
}

///|
test "simple_span_processor_forwards_force_flush" {
  let exporter = force_flush_probe_exporter()
  let processor = @sdk.SimpleSpanProcessor::new(exporter)
  processor.force_flush()
  assert_eq(exporter.flushes, 1)
  assert_eq(exporter.exports, 0)
  // ForceFlush is not allowed after shutdown, so the closed exporter must not
  // be asked to flush again.
  processor.shutdown()
  processor.force_flush()
  assert_eq(exporter.flushes, 1)
  assert_eq(exporter.shutdowns, 1)
}

///|
test "batch_span_processor_drains_then_forwards_force_flush" {
  let exporter = force_flush_probe_exporter()
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=4,
    flush_interval_millis=0,
  )
  let provider = @sdk.TracerProviderSdk::new(service_name="force-flush")
    .with_span_processor(processor)
    .with_sampler(@sdk.Sampler::always_on())
  let tracer = provider.get_tracer("force-flush")
  tracer.start_root_span("one").end()
  tracer.start_root_span("two").end()
  assert_eq(exporter.exports, 0)
  provider.force_flush()
  assert_eq(exporter.exports, 1)
  assert_eq(exporter.flushes, 1)
  assert_eq(processor.queue_size(), 0)
  provider.shutdown()
  assert_eq(exporter.shutdowns, 1)
}

///|
test "batch_span_processor_forwards_force_flush_without_pending_spans" {
  let exporter = force_flush_probe_exporter()
  let processor = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=4,
    flush_interval_millis=0,
  )
  processor.force_flush()
  assert_eq(exporter.exports, 0)
  assert_eq(exporter.flushes, 1)
  processor.shutdown()
  processor.force_flush()
  assert_eq(exporter.flushes, 1)
}
