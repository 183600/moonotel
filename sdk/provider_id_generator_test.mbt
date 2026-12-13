// The ID generator installed on the provider must drive the IDs of new spans.

///|
test "with_id_generator_is_used_by_the_tracer" {
  let provider = @sdk.TracerProviderSdk::new(service_name="ids").with_id_generator(
    @sdk.IdGenerator::deterministic(42),
  )
  let tracer = provider.get_tracer("ids")
  let span = tracer.start_root_span("op")
  let expected = @sdk.IdGenerator::deterministic(42)
  assert_eq(
    @api.bytes_to_hex(span.context().trace_id()),
    @api.bytes_to_hex(expected.generate_trace_id()),
  )
  assert_eq(
    @api.bytes_to_hex(span.context().span_id()),
    @api.bytes_to_hex(expected.generate_span_id()),
  )
  span.end()
}

// The configured generator can be read back from the provider, for parity with
// the resource, sampler and span-limit accessors.

///|
test "provider_exposes_its_id_generator" {
  let provider = @sdk.TracerProviderSdk::new(service_name="ids-accessor")
  assert_true(provider.id_generator().generates_random_trace_ids())
  let custom = @sdk.IdGenerator::new(
    fn() { Array::make(16, 1) },
    fn() { Array::make(8, 2) },
    trace_id_is_random=true,
  )
  let provider = provider.with_id_generator(custom)
  let generator = provider.id_generator()
  assert_true(generator.generates_random_trace_ids())
  assert_eq(
    @api.bytes_to_hex(generator.generate_trace_id()),
    "01010101010101010101010101010101",
  )
  assert_eq(@api.bytes_to_hex(generator.generate_span_id()), "0202020202020202")
}
