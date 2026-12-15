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
      "\"not-a-number\"", "\" 1\"", "\"1 \"", "\"3x3\"",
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
test "json_decode_rejects_quoted_fractional_values_with_cancelling_exponents" {
  // The exponent cancels every integer digit, but the remaining fractional
  // digits are not all zero, so the value is not an integer and must fail.
  for
    number in [
      "\"1.0e-1\"", "\"0.1e0\"", "\"10e-2\"", "\"100e-3\"", "\"100.0e-3\"",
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

///|
test "json_decode_rejects_quoted_leading_zero_forms" {
  for
    number in [
      "\"01\"", "\"00\"", "\"000.0\"", "\"01e1\"", "\"01.0\"", "\"00e5\"",
    ] {
    assert_eq(
      decode_string_number_body(
        "{\"partialSuccess\":{\"rejectedSpans\":" + number + "}}",
      ),
      @sdk.ExportFailure("malformed OTLP response body"),
    )
  }
}
