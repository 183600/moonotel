///|
test "custom_id_generator_arrays_are_copied" {
  let trace_id = @api.bytes_from_hex("4bf92f359d1e75b7618a2d1f3c4e5a6b").unwrap()
  let span_id = @api.bytes_from_hex("00f067aa0ba902b7").unwrap()
  let generator = @sdk.IdGenerator::new(fn() { trace_id }, fn() { span_id })
  let provider = @sdk.TracerProviderSdk::new(service_name="id-isolation")
    .with_sampler(@sdk.Sampler::always_on())
    .with_id_generator(generator)
  let span = provider.get_tracer("id-isolation").start_root_span("op")
  let context = span.context()
  trace_id[0] = 0
  span_id[0] = 0
  assert_eq(
    @api.bytes_to_hex(context.trace_id()),
    "4bf92f359d1e75b7618a2d1f3c4e5a6b",
  )
  assert_eq(@api.bytes_to_hex(context.span_id()), "00f067aa0ba902b7")
  assert_true(context.is_valid())
  span.end()
}
