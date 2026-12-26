///|
struct GlobalReplacementExporter {
  replacement : @sdk.TracerProviderSdk
}

///|
pub impl @sdk.SpanExporter for GlobalReplacementExporter with fn export_spans(
  self,
  _spans,
) {
  let _ = self
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for GlobalReplacementExporter with fn shutdown(
  self,
) {
  @sdk.set_global_tracer_provider(self.replacement)
}

///|
test "global shutdown preserves a replacement installed during shutdown" {
  @sdk.shutdown_global_tracer_provider()
  let replacement = @sdk.TracerProviderSdk::new(service_name="replacement")
  let exporter = GlobalReplacementExporter::{ replacement, }
  let original = @sdk.TracerProviderSdk::new(service_name="original")
    .with_span_processor(@sdk.SimpleSpanProcessor::new(exporter))
  @sdk.set_global_tracer_provider(original)
  @sdk.shutdown_global_tracer_provider()
  assert_true(original.is_shutdown())
  match @sdk.global_tracer_provider() {
    Some(provider) => assert_false(provider.is_shutdown())
    None => fail("replacement provider was cleared")
  }
  @sdk.shutdown_global_tracer_provider()
  assert_true(replacement.is_shutdown())
}
