// No-op spans returned by a disabled or shut-down provider wrap the supplied
// parent SpanContext, but have no parent of their own. Their parent metadata
// must therefore match `SpanSdk::wrap_context`: an empty parent span ID and an
// unknown parent origin.

///|
test "noop_span_from_a_shut_down_provider_has_no_parent_metadata" {
  let provider = @sdk.TracerProviderSdk::new(service_name="svc").with_span_processor(
    @sdk.SimpleSpanProcessor::new(@sdk.InMemorySpanExporter::new()),
  )
  let tracer = provider.get_tracer("noop-parent")
  let parent = @api.span_context(
    @api.bytes_from_hex("0102030405060708090a0b0c0d0e0f10").unwrap(),
    @api.bytes_from_hex("1112131415161718").unwrap(),
    @api.TRACE_FLAGS_SAMPLED,
    tracestate="vendor=value",
    is_remote=true,
  )
  provider.shutdown()
  let span = tracer.start_span("after-shutdown", parent~)
  assert_eq(span.context().trace_id_hex(), parent.trace_id_hex())
  assert_eq(span.context().span_id_hex(), parent.span_id_hex())
  assert_eq(span.context().tracestate(), parent.tracestate())
  assert_true(span.context().is_remote())
  assert_eq(span.parent_span_id().length(), 0)
  assert_eq(span.parent_is_remote(), None)
  let root = tracer.start_span("after-shutdown-root")
  assert_false(root.context().is_valid())
  assert_eq(root.parent_span_id().length(), 0)
  assert_eq(root.parent_is_remote(), None)
}

///|
test "noop_span_from_a_disabled_provider_has_no_parent_metadata" {
  let previous = @env.get_env_var("OTEL_SDK_DISABLED")
  @env.set_env_var("OTEL_SDK_DISABLED", "true")
  let provider = @sdk.TracerProviderSdk::new(service_name="disabled")
  match previous {
    Some(value) => @env.set_env_var("OTEL_SDK_DISABLED", value)
    None => @env.unset_env_var("OTEL_SDK_DISABLED")
  }
  let tracer = provider.get_tracer("noop-parent")
  let parent = @api.span_context(
    @api.bytes_from_hex("101112131415161718191a1b1c1d1e1f").unwrap(),
    @api.bytes_from_hex("2122232425262728").unwrap(),
    @api.TRACE_FLAGS_SAMPLED,
  )
  let span = tracer.start_span("disabled", parent~)
  assert_eq(span.context().trace_id_hex(), parent.trace_id_hex())
  assert_eq(span.context().span_id_hex(), parent.span_id_hex())
  assert_eq(span.parent_span_id().length(), 0)
  assert_eq(span.parent_is_remote(), None)
  let root = tracer.start_span("disabled-root")
  assert_false(root.context().is_valid())
  assert_eq(root.parent_span_id().length(), 0)
  assert_eq(root.parent_is_remote(), None)
}
