// Instrumentation scope metadata: the tracer exposes the name, version,
// schema URL and attributes supplied at creation, and each span snapshot
// carries the same scope identity for exporters.

///|
test "tracer_carries_instrumentation_scope_metadata" {
  let exporter = @sdk.InMemorySpanExporter::new()
  let provider = @sdk.TracerProviderSdk::new(service_name="scope-metadata")
    .with_span_processor(@sdk.SimpleSpanProcessor::new(exporter))
    .with_sampler(@sdk.Sampler::always_on())
  let attributes : Map[String, @sdk.AttributeValue] = Map([
    ("scope.attr", @sdk.StringValue("value")),
    ("", @sdk.StringValue("dropped")),
  ])
  let tracer = provider.get_tracer(
    "scope-name",
    version="1.2.3",
    schema_url="https://opentelemetry.io/schemas/1.27.0",
    attributes~,
  )
  assert_eq(tracer.scope_name(), "scope-name")
  assert_eq(tracer.scope_version(), "1.2.3")
  assert_eq(
    tracer.scope_schema_url(),
    "https://opentelemetry.io/schemas/1.27.0",
  )
  let copied = tracer.scope_attributes()
  assert_eq(copied.length(), 1)
  assert_eq(copied.get("scope.attr"), Some(@sdk.StringValue("value")))
  // The returned map is a copy: mutating it cannot change the tracer.
  copied.set("scope.attr", @sdk.StringValue("changed"))
  assert_eq(
    tracer.scope_attributes().get("scope.attr"),
    Some(@sdk.StringValue("value")),
  )
  let span = tracer.start_root_span("scope-op")
  span.end()
  let exported = exporter.exported_spans()
  assert_eq(exported.length(), 1)
  assert_eq(exported[0].scope_name, "scope-name")
  assert_eq(exported[0].scope_version, "1.2.3")
  assert_eq(
    exported[0].scope_schema_url,
    "https://opentelemetry.io/schemas/1.27.0",
  )
  assert_eq(exported[0].scope_attributes.length(), 1)
  assert_eq(
    exported[0].scope_attributes.get("scope.attr"),
    Some(@sdk.StringValue("value")),
  )
}

///|
test "tracer_scope_metadata_defaults_to_empty" {
  let tracer = @sdk.TracerProviderSdk::new().get_tracer("plain-scope")
  assert_eq(tracer.scope_schema_url(), "")
  assert_eq(tracer.scope_attributes().length(), 0)
}
