// Regression tests for numeric fields whose protobuf JSON representation is
// not the signed decimal form: `fixed64` timestamps are unsigned, and a
// negative-zero double keeps its sign bit.

///|
test "json_encoder_writes_timestamps_as_unsigned_fixed64_strings" {
  let base = json_test_span()
  let event = { ..base.events[0], time_unix_nano: -3L, }
  let span : @sdk.SpanData = {
    ..base,
    start_time_unix_nano: -1L,
    end_time_unix_nano: -2L,
    events: [event],
  }
  let text = @utf8.decode_lossy(@otlp.encode_trace_request_json([span]))
  // `fixed64` is unsigned: -1 is encoded as 0xFFFFFFFFFFFFFFFF.
  assert_true(text.contains("\"startTimeUnixNano\":\"18446744073709551615\""))
  assert_true(text.contains("\"endTimeUnixNano\":\"18446744073709551614\""))
  assert_true(text.contains("\"timeUnixNano\":\"18446744073709551613\""))
  // Signed int attributes still use the signed decimal form.
  assert_true(text.contains("\"intValue\":\"42\""))
}

///|
test "json_encoder_writes_decimal_tails_with_one_leading_digit" {
  let base = json_test_span()
  let span : @sdk.SpanData = {
    ..base,
    start_time_unix_nano: 10_000_000_000_000_000L,
    end_time_unix_nano: 9_999L,
  }
  let text = @utf8.decode_lossy(@otlp.encode_trace_request_json([span]))
  assert_true(text.contains("\"startTimeUnixNano\":\"10000000000000000\""))
  assert_true(text.contains("\"endTimeUnixNano\":\"9999\""))
}

///|
test "json_encoder_preserves_negative_zero_doubles" {
  let base = json_test_span()
  let attributes = base.attributes.copy()
  attributes.set("negzero", @sdk.DoubleValue(-0.0))
  let span : @sdk.SpanData = { ..base, attributes, }
  let root = encode_json([span])
  let group = json_array_value(json_member(root, "resourceSpans"))[0]
  let json_span = json_span_of(group, 0)
  let value = json_attribute(json_span, "negzero").unwrap()
  let number = json_number_value(json_member(value, "doubleValue"))
  // The integer token `-0` is decoded as positive zero by some protobuf JSON
  // parsers, so the encoder writes an explicit fractional part.
  assert_true(
    @utf8.decode_lossy(@otlp.encode_trace_request_json([span])).contains(
      "\"doubleValue\":-0.0",
    ),
  )
  assert_eq(number.reinterpret_as_uint64(), 0x8000000000000000UL)
}

///|
test "json_encoder_writes_negative_int_attributes_as_signed_decimal_strings" {
  let base = json_test_span()
  let attributes = base.attributes.copy()
  attributes.set("negative", @sdk.IntValue(-42L))
  attributes.set("large_negative", @sdk.IntValue(-9223372036854775807L))
  let span : @sdk.SpanData = { ..base, attributes, }
  let text = @utf8.decode_lossy(@otlp.encode_trace_request_json([span]))
  // Protobuf JSON encodes signed int64 values as decimal strings.
  assert_true(text.contains("\"intValue\":\"-42\""))
  assert_true(text.contains("\"intValue\":\"-9223372036854775807\""))
  // The document remains valid JSON.
  let _ = parse_json_text(text)
}
