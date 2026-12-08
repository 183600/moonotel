// Tests for `SamplingResult` annotations: attributes and tracestate returned by
// a custom sampler must reach the new span without changing the decision-only
// `SamplingDecision` API.

///|
fn result_sampler(
  attributes : Map[String, @sdk.AttributeValue],
  tracestate : String?,
) -> @sdk.Sampler {
  @sdk.Sampler::new_result("AnnotatingSampler", fn(_parameters) {
    @sdk.sampling_result(
      @sdk.sampling_decision_record_and_sample(),
      attributes~,
      tracestate?,
    )
  })
}

///|
test "sampler_result_attributes_supplement_explicit_span_attributes" {
  let exporter = @sdk.InMemorySpanExporter::new()
  let sampler_attributes : Map[String, @sdk.AttributeValue] = Map([
    ("sampling.reason", @sdk.StringValue("rule")),
    ("shared", @sdk.StringValue("sampler")),
  ])
  let provider = @sdk.TracerProviderSdk::new(service_name="sampler-result")
    .with_sampler(result_sampler(sampler_attributes, Some("sampled=yes")))
    .with_span_processor(@sdk.SimpleSpanProcessor::new(exporter))
  let explicit : Map[String, @sdk.AttributeValue] = Map([
    ("shared", @sdk.StringValue("caller")),
  ])
  let span = provider
    .get_tracer("sampler-result")
    .start_span("op", attributes=explicit)
  assert_eq(
    span.attributes().get("sampling.reason"),
    Some(@sdk.StringValue("rule")),
  )
  assert_eq(span.attributes().get("shared"), Some(@sdk.StringValue("caller")))
  assert_eq(span.context().tracestate(), "sampled=yes")
  span.end()
  let exported = exporter.exported_spans()[0]
  assert_eq(
    exported.attributes.get("sampling.reason"),
    Some(@sdk.StringValue("rule")),
  )
  assert_eq(exported.attributes.get("shared"), Some(@sdk.StringValue("caller")))
  assert_eq(exported.span_context.tracestate(), "sampled=yes")
}

///|
test "sampler_result_without_tracestate_keeps_the_parent_tracestate" {
  let parent = @api.span_context(
    Array::make(16, 3),
    Array::make(8, 4),
    @api.TRACE_FLAGS_SAMPLED,
    tracestate="parent=kept",
  )
  let sampler = result_sampler(Map([]), None)
  let provider = @sdk.TracerProviderSdk::new(service_name="sampler-result").with_sampler(
    sampler,
  )
  let child = provider.get_tracer("sampler-result").start_span("child", parent~)
  assert_eq(child.context().tracestate(), "parent=kept")
}

///|
test "sampler_result_empty_tracestate_clears_the_parent_tracestate" {
  let parent = @api.span_context(
    Array::make(16, 5),
    Array::make(8, 6),
    @api.TRACE_FLAGS_SAMPLED,
    tracestate="parent=removed",
  )
  let sampler = result_sampler(Map([]), Some(""))
  let provider = @sdk.TracerProviderSdk::new(service_name="sampler-result").with_sampler(
    sampler,
  )
  let child = provider.get_tracer("sampler-result").start_span("child", parent~)
  assert_eq(child.context().tracestate(), "")
}

///|
test "parent_based_forwards_annotations_from_its_delegate" {
  let root_attributes : Map[String, @sdk.AttributeValue] = Map([
    ("sampling.delegate", @sdk.StringValue("root")),
  ])
  let root = result_sampler(root_attributes, Some("delegate=yes"))
  let sampler = @sdk.Sampler::parent_based(root, local_parent_sampled=root)
  let provider = @sdk.TracerProviderSdk::new(service_name="sampler-result").with_sampler(
    sampler,
  )
  let tracer = provider.get_tracer("sampler-result")
  let root_span = tracer.start_root_span("root")
  assert_eq(
    root_span.attributes().get("sampling.delegate"),
    Some(@sdk.StringValue("root")),
  )
  assert_eq(root_span.context().tracestate(), "delegate=yes")
  let parent = @api.span_context(
    Array::make(16, 7),
    Array::make(8, 8),
    @api.TRACE_FLAGS_SAMPLED,
  )
  let child = tracer.start_span("child", parent~)
  assert_eq(
    child.attributes().get("sampling.delegate"),
    Some(@sdk.StringValue("root")),
  )
  assert_eq(child.context().tracestate(), "delegate=yes")
}

///|
test "sampling_result_builders_replace_attributes_and_tracestate" {
  let attributes : Map[String, @sdk.AttributeValue] = Map([
    ("sampling.reason", @sdk.StringValue("manual")),
  ])
  let result = @sdk.sampling_result(@sdk.sampling_decision_record_only())
    .with_attributes(attributes)
    .with_tracestate("manual=yes")
  assert_eq(
    result.attributes.get("sampling.reason"),
    Some(@sdk.StringValue("manual")),
  )
  assert_eq(result.tracestate, Some("manual=yes"))
  let cleared = result.with_tracestate("")
  assert_eq(cleared.tracestate, Some(""))
}

///|
test "always_record_preserves_annotations_when_converting_drop" {
  let attributes : Map[String, @sdk.AttributeValue] = Map([
    ("sampling.reason", @sdk.StringValue("dropped")),
  ])
  let root = @sdk.Sampler::new_result("DroppingSampler", fn(_parameters) {
    @sdk.sampling_result(
      @sdk.sampling_decision_drop(),
      attributes~,
      tracestate="recorded=yes",
    )
  })
  let sampler = @sdk.Sampler::always_record(root)
  let provider = @sdk.TracerProviderSdk::new(service_name="sampler-result").with_sampler(
    sampler,
  )
  let span = provider.get_tracer("sampler-result").start_root_span("root")
  assert_true(span.is_recording())
  assert_false(span.context().is_sampled())
  assert_eq(
    span.attributes().get("sampling.reason"),
    Some(@sdk.StringValue("dropped")),
  )
  assert_eq(span.context().tracestate(), "recorded=yes")
}

///|
test "sampler_attributes_do_not_displace_explicit_attributes_under_limit" {
  let sampler_attributes : Map[String, @sdk.AttributeValue] = Map([
    ("sampling.reason", @sdk.StringValue("rule")),
  ])
  let provider = @sdk.TracerProviderSdk::new(service_name="sampler-result")
    .with_sampler(result_sampler(sampler_attributes, None))
    .with_span_limits(@sdk.SpanLimits::new(attribute_count_limit=1))
  let explicit : Map[String, @sdk.AttributeValue] = Map([
    ("http.request.method", @sdk.StringValue("GET")),
  ])
  let span = provider
    .get_tracer("sampler-result")
    .start_span("op", attributes=explicit)
  assert_eq(
    span.attributes().get("http.request.method"),
    Some(@sdk.StringValue("GET")),
  )
  assert_eq(span.attributes().get("sampling.reason"), None)
  assert_eq(span.attributes().length(), 1)
  assert_eq(span.dropped_attributes_count(), 1)
}
