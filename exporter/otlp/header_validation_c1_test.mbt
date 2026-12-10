// Unicode C1 controls (U+0080-U+009F) are control characters even though their
// UTF-8 bytes fall under HTTP obs-text. The SDK header contract rejects every
// control character except HTAB.

///|
test "header_validation_rejects_unicode_c1_controls" {
  for value in ["a\u{80}b", "a\u{85}b", "a\u{9f}b"] {
    assert_false(@otlp.is_valid_http_header_value(value))
  }
  // A non-breaking space is printable non-ASCII text, not a C1 control.
  assert_true(@otlp.is_valid_http_header_value("a\u{a0}b"))
  assert_true(@otlp.is_valid_http_header_value("café ☕"))
}

///|
test "percent_encoded_c1_controls_are_dropped_from_environment_headers" {
  @env.set_env_var("OTEL_EXPORTER_OTLP_HEADERS", "x-c1=%C2%80,x-ok=value")
  let config = @otlp.OtlpHttpConfig::from_env()
  @env.unset_env_var("OTEL_EXPORTER_OTLP_HEADERS")
  assert_eq(config.headers.get("x-c1"), None)
  assert_eq(config.headers.get("x-ok"), Some("value"))
}

///|
test "percent_encoded_ascii_controls_are_dropped_from_environment_headers" {
  @env.set_env_var(
    "OTEL_EXPORTER_OTLP_HEADERS", "x-nul=%00,x-lf=%0A,x-cr=%0D,x-del=%7F,x-tab=%09,x-ok=value",
  )
  let config = @otlp.OtlpHttpConfig::from_env()
  @env.unset_env_var("OTEL_EXPORTER_OTLP_HEADERS")
  for name in ["x-nul", "x-lf", "x-cr", "x-del"] {
    assert_eq(config.headers.get(name), None)
  }
  assert_eq(config.headers.get("x-tab"), Some("\t"))
  assert_eq(config.headers.get("x-ok"), Some("value"))
}
