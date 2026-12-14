// A shutdown requested from an exporter callback must not close the exporter
// before that callback returns.

///|
struct ShutdownDuringSimpleCallbackExporter {
  processor : Ref[&@sdk.SpanProcessor?]
  mut request_on_export : Bool
  mut closed : Bool
  mut shutdowns : Int32
  mut exports_after_shutdown : Int32
  mut flushes : Int32
  mut closed_during_force_flush : Int32
}

///|
pub impl @sdk.SpanExporter for ShutdownDuringSimpleCallbackExporter with fn export_spans(
  self,
  spans,
) {
  let _ = spans
  if self.request_on_export {
    self.request_on_export = false
    match self.processor.val {
      Some(processor) => processor.shutdown()
      None => ()
    }
    if self.closed {
      self.exports_after_shutdown = self.exports_after_shutdown + 1
    }
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ShutdownDuringSimpleCallbackExporter with fn force_flush(
  self,
) {
  self.flushes = self.flushes + 1
  match self.processor.val {
    Some(processor) => processor.shutdown()
    None => ()
  }
  if self.closed {
    self.closed_during_force_flush = self.closed_during_force_flush + 1
  }
}

///|
pub impl @sdk.SpanExporter for ShutdownDuringSimpleCallbackExporter with fn shutdown(
  self,
) {
  self.closed = true
  self.shutdowns = self.shutdowns + 1
}

///|
test "simple_force_flush_defers_exporter_shutdown_until_hook_returns" {
  let exporter : ShutdownDuringSimpleCallbackExporter = {
    processor: Ref(None),
    request_on_export: false,
    closed: false,
    shutdowns: 0,
    exports_after_shutdown: 0,
    flushes: 0,
    closed_during_force_flush: 0,
  }
  let processor = @sdk.SimpleSpanProcessor::new(exporter)
  exporter.processor.val = Some(processor)
  processor.force_flush()
  assert_true(processor.is_shutdown())
  assert_eq(exporter.flushes, 1)
  assert_eq(exporter.closed_during_force_flush, 0)
  assert_eq(exporter.shutdowns, 1)
}

///|
test "simple_on_end_defers_exporter_shutdown_until_export_returns" {
  let exporter : ShutdownDuringSimpleCallbackExporter = {
    processor: Ref(None),
    request_on_export: true,
    closed: false,
    shutdowns: 0,
    exports_after_shutdown: 0,
    flushes: 0,
    closed_during_force_flush: 0,
  }
  let processor = @sdk.SimpleSpanProcessor::new(exporter)
  exporter.processor.val = Some(processor)
  let provider = @sdk.TracerProviderSdk::new(
      service_name="simple-shutdown-reentrancy",
    )
    .with_span_processor(processor)
    .with_sampler(@sdk.Sampler::always_on())
  let tracer = provider.get_tracer("simple-shutdown-reentrancy")
  tracer.start_root_span("shutdown-on-end").end()
  assert_true(processor.is_shutdown())
  assert_eq(exporter.exports_after_shutdown, 0)
  assert_eq(exporter.shutdowns, 1)
  provider.shutdown()
}
