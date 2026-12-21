// Tests for the OTLP/JSON `ExportTraceServiceResponse` decoder.

///|
fn decode_json_body(text : String) -> @sdk.ExportResult {
  @otlp.decode_export_response_json(@utf8.encode(text))
}

///|
fn json_failure_message(result : @sdk.ExportResult) -> String {
  match result {
    @sdk.ExportFailure(message) => message
    @sdk.ExportSuccess => abort("expected an export failure")
  }
}

///|
test "json_decode_empty_body_is_success" {
  assert_eq(@otlp.decode_export_response_json(b""), @sdk.ExportSuccess)
}

///|
test "json_decode_whitespace_only_is_success" {
  assert_eq(decode_json_body(" \n\t "), @sdk.ExportSuccess)
}

///|
test "json_decode_rejects_oversized_response_body" {
  // Whitespace-only bodies parse as success up to the 4 MiB limit; one byte
  // more must be rejected before parsing, as required by the OTLP spec.
  let at_limit : Bytes = Bytes::make(4194304, b' ')
  assert_eq(@otlp.decode_export_response_json(at_limit), @sdk.ExportSuccess)
  let oversized : Bytes = Bytes::make(4194305, b' ')
  match @otlp.decode_export_response_json(oversized) {
    @sdk.ExportFailure(message) => assert_true(message.contains("4 MiB"))
    @sdk.ExportSuccess => abort("expected an export failure")
  }
}

///|
test "json_decode_empty_object_is_success" {
  assert_eq(decode_json_body("{}"), @sdk.ExportSuccess)
}

///|
test "json_decode_empty_partial_success_is_success" {
  assert_eq(decode_json_body("{\"partialSuccess\":{}}"), @sdk.ExportSuccess)
  assert_eq(
    decode_json_body("{\"partialSuccess\":{\"rejectedSpans\":\"0\"}}"),
    @sdk.ExportSuccess,
  )
  assert_eq(
    decode_json_body("{\"partialSuccess\":{\"rejectedSpans\":0}}"),
    @sdk.ExportSuccess,
  )
}

///|
test "json_decode_partial_success_rejected_spans_string" {
  let message = json_failure_message(
    decode_json_body("{\"partialSuccess\":{\"rejectedSpans\":\"3\"}}"),
  )
  assert_true(message.contains("rejected 3 span(s)"))
}

///|
test "json_decode_partial_success_rejected_spans_number" {
  let message = json_failure_message(
    decode_json_body("{\"partialSuccess\":{\"rejectedSpans\":2}}"),
  )
  assert_true(message.contains("rejected 2 span(s)"))
}

///|
test "json_decode_warning_only_partial_success_is_success" {
  assert_eq(
    decode_json_body("{\"partialSuccess\":{\"errorMessage\":\"boom\"}}"),
    @sdk.ExportSuccess,
  )
}

///|
test "json_decode_partial_success_rejected_and_message" {
  let message = json_failure_message(
    decode_json_body(
      "{\"partialSuccess\":{\"rejectedSpans\":\"5\",\"errorMessage\":\"bad data\"}}",
    ),
  )
  assert_true(message.contains("rejected 5 span(s)"))
  assert_true(message.contains("bad data"))
}

///|
test "json_decode_partial_success_escaped_message" {
  let message = json_failure_message(
    decode_json_body(
      "{\"partialSuccess\":{\"rejectedSpans\":1,\"errorMessage\":\"say \\\"hi\\\"\\nnow\"}}",
    ),
  )
  assert_true(message.contains("say \"hi\"\nnow"))
}

///|
test "json_decode_partial_success_handles_all_simple_escapes" {
  let message = json_failure_message(
    decode_json_body(
      "{\"partialSuccess\":{\"rejectedSpans\":1,\"errorMessage\":\"a\\b\\f\\/\\r\\tz\"}}",
    ),
  )
  assert_true(message.contains("a\u{0008}\u{000C}/\r\tz"))
}

///|
test "json_decode_replaces_lone_surrogates_in_error_message" {
  let message = json_failure_message(
    decode_json_body(
      "{\"partialSuccess\":{\"rejectedSpans\":1,\"errorMessage\":\"x\\uD800y\\uDC00z\"}}",
    ),
  )
  assert_true(message.contains("x\u{FFFD}y\u{FFFD}z"))
}

///|
test "json_decode_skips_unknown_fields" {
  let message = json_failure_message(
    decode_json_body(
      "{\"unknown\":[1,{\"nested\":null}],\"partialSuccess\":{\"rejectedSpans\":\"1\"},\"more\":true}",
    ),
  )
  assert_true(message.contains("rejected 1 span(s)"))
}

///|
test "json_decode_rejects_malformed_numbers_in_unknown_fields" {
  for
    body in [
      "{\"unknown\":1e}", "{\"unknown\":1e+}", "{\"unknown\":-}", "{\"unknown\":1.}",
      "{\"unknown\":1.2.3}", "{\"unknown\":--1}", "{\"unknown\":1+2}", "{\"unknown\":01}",
    ] {
    assert_false(decode_json_body(body).is_success())
  }
}

///|
test "json_decode_rejects_plus_sign_and_leading_zero_numbers" {
  for
    body in [
      "{\"partialSuccess\":{\"rejectedSpans\":\"+5\"}}", "{\"partialSuccess\":{\"rejectedSpans\":+5}}",
      "{\"partialSuccess\":{\"rejectedSpans\":01}}", "{\"partialSuccess\":{\"rejectedSpans\":-01}}",
      "{\"partialSuccess\":{\"rejectedSpans\":00}}", "{\"partialSuccess\":{\"rejectedSpans\":+0}}",
    ] {
    assert_false(decode_json_body(body).is_success())
  }
}

///|
test "json_decode_rejects_fractional_bare_numbers" {
  // A bare number must still be an integer after exponent cancellation.
  for
    number in [
      "0.5", "1.5", "1e-2", "10e-2", "100e-3", "1.0e-1", "0.1e0", "100.0e-3",
    ] {
    assert_eq(
      decode_json_body(
        "{\"partialSuccess\":{\"rejectedSpans\":" + number + "}}",
      ),
      @sdk.ExportFailure("malformed OTLP response body"),
    )
  }
}

///|
test "json_decode_rejects_non_integer_with_huge_negative_exponent" {
  let sb = StringBuilder()
  sb.write_char('1')
  let mut i = 0
  while i < 1000000 {
    sb.write_char('0')
    i = i + 1
  }
  sb.write_string("e-10000000")
  let body = "{\"partialSuccess\":{\"rejectedSpans\":" + sb.to_string() + "}}"
  assert_eq(
    decode_json_body(body),
    @sdk.ExportFailure("malformed OTLP response body"),
  )
}

///|
test "json_decode_accepts_zero_with_huge_exponent" {
  assert_eq(
    decode_json_body("{\"partialSuccess\":{\"rejectedSpans\":0e-10000000}}"),
    @sdk.ExportSuccess,
  )
}

///|
test "json_decode_empty_member_name_is_unknown" {
  // An empty member name is an unknown field. It must not be mistaken for
  // `errorMessage` inside `partialSuccess` (where the decoder has no second
  // known field name), and any JSON value must be skipped.
  assert_eq(decode_json_body("{\"\":\"ignored\"}"), @sdk.ExportSuccess)
  assert_eq(
    decode_json_body("{\"partialSuccess\":{\"\":{\"nested\":true}}}"),
    @sdk.ExportSuccess,
  )
  let message = json_failure_message(
    decode_json_body(
      "{\"partialSuccess\":{\"rejectedSpans\":\"2\",\"\":\"ignored\"}}",
    ),
  )
  assert_true(message.contains("rejected 2 span(s)"))
  assert_false(message.contains("ignored"))
}

///|
test "json_decode_partial_success_skips_unknown_members" {
  let message = json_failure_message(
    decode_json_body(
      "{\"partialSuccess\":{\"extra\":{\"a\":[true,false]},\"rejectedSpans\":\"4\"}}",
    ),
  )
  assert_true(message.contains("rejected 4 span(s)"))
}

///|
test "json_decode_tolerates_whitespace" {
  let message = json_failure_message(
    decode_json_body(
      "  {  \n  \"partialSuccess\" : { \"rejectedSpans\" : \"1\" } }  ",
    ),
  )
  assert_true(message.contains("rejected 1 span(s)"))
}

///|
test "json_decode_malformed_bodies_fail" {
  for
    body in [
      "{", "}", "not json", "false", "{\"partialSuccess\":", "{\"partialSuccess\":{\"errorMessage\":",
      "{\"partialSuccess\":{\"rejectedSpans\":}}", "{\"partialSuccess\":{\"rejectedSpans\":\"1\"}",
      "{\"partialSuccess\":{\"rejectedSpans\":\"1\"}}}", "{} trailing", "{\"partialSuccess\":{\"rejectedSpans\":\"x\"}}",
      "{\"partialSuccess\":{\"rejectedSpans\":\"-1\"}}", "{\"partialSuccess\":{\"errorMessage\":\"unterminated}}",
    ] {
    assert_false(decode_json_body(body).is_success())
  }
}

///|
test "json_decode_rejects_invalid_utf8" {
  // Lossy decoding would replace the malformed bytes with U+FFFD and accept
  // these otherwise well-formed JSON bodies as unknown fields.
  for
    body in [
      b"{\"unknown\":\"\xff\"}", b"{\"unknown\":\"\xc3\"}", b"{\"unknown\":\"\xed\xa0\x80\"}",
    ] {
    assert_false(@otlp.decode_export_response_json(body).is_success())
  }
}

///|
test "json_decode_rejects_deep_nesting" {
  let sb = StringBuilder()
  sb.write_string("{\"unknown\":")
  let mut i = 0
  while i < 80 {
    sb.write_char('[')
    i = i + 1
  }
  let mut j = 0
  while j < 80 {
    sb.write_char(']')
    j = j + 1
  }
  sb.write_char('}')
  assert_false(decode_json_body(sb.to_string()).is_success())
}

///|
fn nested_unknown_body(depth : Int32) -> String {
  let sb = StringBuilder()
  sb.write_string("{\"unknown\":")
  let mut i = 0
  while i < depth {
    sb.write_char('[')
    i = i + 1
  }
  sb.write_char('0')
  let mut j = 0
  while j < depth {
    sb.write_char(']')
    j = j + 1
  }
  sb.write_char('}')
  sb.to_string()
}

///|
test "json_decode_nesting_depth_limit_is_inclusive" {
  assert_eq(decode_json_body(nested_unknown_body(64)), @sdk.ExportSuccess)
  assert_false(decode_json_body(nested_unknown_body(65)).is_success())
}

///|
fn nested_unknown_object_body(depth : Int32) -> String {
  let sb = StringBuilder()
  sb.write_string("{\"unknown\":")
  let mut i = 0
  while i < depth {
    sb.write_string("{\"a\":")
    i = i + 1
  }
  sb.write_char('0')
  let mut j = 0
  while j < depth {
    sb.write_char('}')
    j = j + 1
  }
  sb.write_char('}')
  sb.to_string()
}

///|
test "json_decode_object_nesting_depth_limit_is_inclusive" {
  assert_eq(
    decode_json_body(nested_unknown_object_body(64)),
    @sdk.ExportSuccess,
  )
  assert_false(decode_json_body(nested_unknown_object_body(65)).is_success())
}

///|
fn nested_partial_success_unknown_body(depth : Int32) -> String {
  let sb = StringBuilder()
  sb.write_string("{\"partialSuccess\":{\"unknown\":")
  let mut i = 0
  while i < depth {
    sb.write_char('[')
    i = i + 1
  }
  sb.write_char('0')
  let mut j = 0
  while j < depth {
    sb.write_char(']')
    j = j + 1
  }
  sb.write_string("}}")
  sb.to_string()
}

///|
test "json_decode_partial_success_unknown_counts_enclosing_object" {
  assert_eq(
    decode_json_body(nested_partial_success_unknown_body(63)),
    @sdk.ExportSuccess,
  )
  assert_false(
    decode_json_body(nested_partial_success_unknown_body(64)).is_success(),
  )
}

///|
test "json_decode_preserves_raw_unicode_after_escapes" {
  let message = json_failure_message(
    decode_json_body(
      "{\"partialSuccess\":{\"rejectedSpans\":1,\"errorMessage\":\"line\\n世界 café \\u0041\"}}",
    ),
  )
  assert_true(message.contains("line\n世界 café A"))
}

///|
test "json_decode_handles_unicode_escapes" {
  let message = json_failure_message(
    decode_json_body(
      "{\"partialSuccess\":{\"rejectedSpans\":1,\"errorMessage\":\"\\u0041\\u00e9\\uD83D\\uDE00\"}}",
    ),
  )
  assert_true(message.contains("A\u{00E9}\u{1F600}"))
}
