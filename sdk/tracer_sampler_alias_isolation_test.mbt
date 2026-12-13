// A sampler receives its own copies of the span inputs, but it must not be
// able to change the caller-owned values that are later recorded on the span.
// This guards against a sampler closure that captures and mutates the original
// attribute map or link array instead of the copies in its parameters.

///|
test "sampler cannot mutate caller-owned attributes or links" {
  let exporter = @sdk.InMemorySpanExporter::new()
  let link_context = @api.span_context(
    Array::make(16, 3),
    Array::make(8, 4),
    @api.TRACE_FLAGS_SAMPLED,
  )
  let expected_link_trace = link_context.trace_id_hex()
  let attributes : Map[String, @sdk.AttributeValue] = Map([])
  attributes.set("kept", @sdk.StringValue("original"))
  let links = [@sdk.SpanLink::new(link_context)]
  let sampler = @sdk.Sampler::new("AliasMutatingSampler", fn(_parameters) {
    attributes.set("kept", @sdk.StringValue("mutated"))
    links[0] = @sdk.SpanLink::new(@api.invalid_span_context())
    @sdk.sampling_decision_record_and_sample()
  })
  let provider = @sdk.TracerProviderSdk::new(service_name="alias-isolation")
    .with_sampler(sampler)
    .with_span_processor(@sdk.SimpleSpanProcessor::new(exporter))
  let span = provider
    .get_tracer("alias-isolation")
    .start_span("op", attributes~, links~)
  assert_eq(span.attributes().get("kept"), Some(@sdk.StringValue("original")))
  assert_eq(span.links()[0].span_context.trace_id_hex(), expected_link_trace)
  span.end()
  let exported = exporter.exported_spans()[0]
  assert_eq(
    exported.attributes.get("kept"),
    Some(@sdk.StringValue("original")),
  )
  assert_eq(exported.links[0].span_context.trace_id_hex(), expected_link_trace)
}
