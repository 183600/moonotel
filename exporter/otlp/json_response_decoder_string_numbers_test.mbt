// Proto3 JSON allows an int64 field to be encoded as a string containing any
// valid JSON number, including exponent or decimal notation, as long as the
// value is an integer. `rejectedSpans` must accept those quoted whole-number
// forms just like the unquoted forms.

///|
fn decode_string_number_body(text : String) -> @sdk.ExportResult {
  @otlp.decode_export_response_json(@utf8.encode(text))
}

///|
fn string_number_failure_message(result : @sdk.ExportResult) -> String {
  match result {
    @sdk.ExportFailure(message) => message
    @sdk.ExportSuccess => abort("expected an export failure")
  }
}

///|
test "json_decode_accepts_quoted_whole_number_forms" {
  let cases = [
    ("\"2e2\"", "200"),
    ("\"3.0\"", "3"),
    ("\"1e+2\"", "100"),
    ("\"12300e-2\"", "123"),
    ("\"9223372036854775807.0\"", "9223372036854775807"),
  ]
  for pair in cases {
    let (number, expected) = pair
    let message = string_number_failure_message(
      decode_string_number_body(
        "{\"partialSuccess\":{\"rejectedSpans\":" + number + "}}",
      ),
    )
    assert_true(message.contains("rejected " + expected + " span(s)"))
  }
}

///|
test "json_decode_accepts_quoted_zero_with_exponent" {
  assert_eq(
    decode_string_number_body(
      "{\"partialSuccess\":{\"rejectedSpans\":\"0e5\"}}",
    ),
    @sdk.ExportSuccess,
  )
}

///|
test "json_decode_rejects_quoted_fractional_or_malformed_forms" {
  for
    number in [
      "\"1e-2\"", "\"1.5\"", "\"+1\"", "\"9223372036854775808\"", "\"1e999999999\"",
      "\"not-a-number\"",
    ] {
    assert_eq(
      decode_string_number_body(
        "{\"partialSuccess\":{\"rejectedSpans\":" + number + "}}",
      ),
      @sdk.ExportFailure("malformed OTLP response body"),
    )
  }
}

///|
test "json_decode_rejects_quoted_negative_rejected_spans" {
  assert_eq(
    decode_string_number_body(
      "{\"partialSuccess\":{\"rejectedSpans\":\"-1e0\"}}",
    ),
    @sdk.ExportFailure("malformed OTLP response body"),
  )
}
