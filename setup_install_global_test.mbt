// `setup` installs the provider globally by default; `install_global=false`
// keeps it private so tests and applications can own several providers.

///|
test "setup_with_install_global_false_does_not_install_a_global_provider" {
  @moonotel.shutdown_global_tracer_provider()
  let provider = @moonotel.setup(
    service_name="private-provider",
    exporters=["none"],
    install_global=false,
  )
  assert_true(@moonotel.global_tracer_provider() is None)
  let tracer = provider.get_tracer("private-scope")
  let span = tracer.start_root_span("private-op")
  assert_true(span.is_recording())
  span.end()
  provider.shutdown()
  assert_true(@moonotel.global_tracer_provider() is None)
}

///|
test "setup_with_install_global_false_keeps_the_existing_global_provider" {
  @moonotel.shutdown_global_tracer_provider()
  let exporter = @sdk.InMemorySpanExporter::new()
  let existing = @moonotel.TracerProviderSdk::new(service_name="existing").with_span_processor(
    @moonotel.SimpleSpanProcessor::new(exporter),
  )
  @moonotel.set_global_tracer_provider(existing)
  defer @moonotel.shutdown_global_tracer_provider()
  let private = @moonotel.setup(
    service_name="private-provider",
    exporters=["none"],
    install_global=false,
  )
  let tracer = @moonotel.global_tracer("global-scope")
  tracer.start_root_span("global-op").end()
  assert_eq(exporter.span_count(), 1)
  assert_eq(exporter.exported_spans()[0].name, "global-op")
  private.shutdown()
}
