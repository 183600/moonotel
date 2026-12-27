// Tests for JSON `null` handling in the OTLP/JSON response decoder. Proto3
// JSON accepts `null` for any field and treats it as the field's default.

///|
test "json_decode_null_partial_success_is_success" {
  assert_eq(
    @otlp.decode_export_response_json(@utf8.encode("{\"partialSuccess\":null}")),
    @sdk.ExportSuccess,
  )
  assert_eq(
    @otlp.decode_export_response_json(
      @utf8.encode("{\"partialSuccess\" : null }"),
    ),
    @sdk.ExportSuccess,
  )
}

///|
test "json_decode_null_partial_success_members_are_defaults" {
  assert_eq(
    @otlp.decode_export_response_json(
      @utf8.encode(
        "{\"partialSuccess\":{\"rejectedSpans\":null,\"errorMessage\":null}}",
      ),
    ),
    @sdk.ExportSuccess,
  )
}

///|
test "json_decode_top_level_null_is_success" {
  assert_eq(
    @otlp.decode_export_response_json(@utf8.encode("null")),
    @sdk.ExportSuccess,
  )
  assert_eq(
    @otlp.decode_export_response_json(@utf8.encode(" \n null \t ")),
    @sdk.ExportSuccess,
  )
}

///|
test "json_decode_rejects_invalid_top_level_null" {
  for body in ["nul", "nullx", "null {}", "null,", "NULL"] {
    assert_false(
      @otlp.decode_export_response_json(@utf8.encode(body)).is_success(),
    )
  }
}

///|
test "json_decode_null_rejected_count_with_message_is_a_warning" {
  assert_eq(
    @otlp.decode_export_response_json(
      @utf8.encode(
        "{\"partialSuccess\":{\"rejectedSpans\":null,\"errorMessage\":\"boom\"}}",
      ),
    ),
    @sdk.ExportSuccess,
  )
}
