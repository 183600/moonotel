// ProtoJSON gives duplicate object keys last-wins semantics. A repeated
// `partialSuccess` field therefore replaces earlier occurrences instead of
// merging with them: omitted fields reset to their defaults.

///|
fn decode_duplicate_body(text : String) -> @sdk.ExportResult {
  @otlp.decode_export_response_json(@utf8.encode(text))
}

///|
fn duplicate_failure_message(result : @sdk.ExportResult) -> String {
  match result {
    @sdk.ExportFailure(message) => message
    @sdk.ExportSuccess => abort("expected an export failure")
  }
}

///|
test "json_repeated_partial_success_last_occurrence_wins" {
  // The later occurrence only sets `errorMessage`, so its omitted
  // `rejectedSpans` resets to zero and the overall response is a success.
  assert_eq(
    decode_duplicate_body(
      "{\"partialSuccess\":{\"rejectedSpans\":\"3\",\"errorMessage\":\"bad\"},\"partialSuccess\":{\"errorMessage\":\"still bad\"}}",
    ),
    @sdk.ExportSuccess,
  )
}

///|
test "json_repeated_partial_success_drops_earlier_error_message" {
  // A later occurrence that only sets `rejectedSpans` replaces the earlier
  // rejection and clears its error message.
  let message = duplicate_failure_message(
    decode_duplicate_body(
      "{\"partialSuccess\":{\"rejectedSpans\":\"1\",\"errorMessage\":\"first\"},\"partialSuccess\":{\"rejectedSpans\":\"2\"}}",
    ),
  )
  assert_true(message.contains("rejected 2 span(s)"))
  assert_false(message.contains("first"))
}

///|
test "json_repeated_partial_success_empty_object_resets_earlier_values" {
  // An empty partial-success object replaces the earlier one, so all of its
  // fields are the defaults and the response is a success.
  assert_eq(
    decode_duplicate_body(
      "{\"partialSuccess\":{\"rejectedSpans\":\"4\"},\"partialSuccess\":{}}",
    ),
    @sdk.ExportSuccess,
  )
}

///|
test "json_repeated_partial_success_explicit_defaults_clear_earlier_values" {
  // An explicit zero count and an explicit empty message overwrite the earlier
  // values, making the response a full success.
  assert_eq(
    decode_duplicate_body(
      "{\"partialSuccess\":{\"rejectedSpans\":3,\"errorMessage\":\"bad\"},\"partialSuccess\":{\"rejectedSpans\":0,\"errorMessage\":\"\"}}",
    ),
    @sdk.ExportSuccess,
  )
}

///|
test "json_repeated_partial_success_null_resets_to_defaults" {
  // JSON `null` denotes an empty message, so it clears earlier values.
  assert_eq(
    decode_duplicate_body(
      "{\"partialSuccess\":{\"rejectedSpans\":5,\"errorMessage\":\"bad\"},\"partialSuccess\":null}",
    ),
    @sdk.ExportSuccess,
  )
}
