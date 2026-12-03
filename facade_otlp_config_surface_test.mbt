// The facade re-exports the OTLP configuration surface so facade-only users
// can inspect and normalize exporter settings without importing `exporter/otlp`.

///|
test "facade_reexports_otlp_size_defaults_and_normalization" {
  assert_eq(@moonotel.OTLP_DEFAULT_MAX_REQUEST_SIZE, 67108864)
  assert_eq(@moonotel.OTLP_DEFAULT_MAX_RESPONSE_SIZE, 4194304)
  assert_eq(
    @moonotel.normalize_size_limit(
      None,
      @moonotel.OTLP_DEFAULT_MAX_REQUEST_SIZE,
    ),
    @moonotel.OTLP_DEFAULT_MAX_REQUEST_SIZE,
  )
  assert_eq(
    @moonotel.normalize_size_limit(
      Some(0),
      @moonotel.OTLP_DEFAULT_MAX_RESPONSE_SIZE,
    ),
    @moonotel.OTLP_DEFAULT_MAX_RESPONSE_SIZE,
  )
  assert_eq(@moonotel.normalize_size_limit(Some(1024), 4096), 1024)
}

///|
test "facade_reexports_otlp_protocol_helpers" {
  assert_true(@moonotel.is_supported_protocol("http/protobuf"))
  assert_true(@moonotel.is_supported_protocol(" HTTP/JSON "))
  assert_false(@moonotel.is_supported_protocol("grpc"))
  assert_true(@moonotel.is_json_protocol("http/json"))
  assert_false(@moonotel.is_json_protocol("http/protobuf"))
  assert_eq(@moonotel.effective_protocol(""), "http/protobuf")
  assert_eq(@moonotel.effective_protocol(" HTTP/JSON "), "http/json")
  assert_eq(@moonotel.effective_compression(""), "none")
  assert_eq(@moonotel.effective_compression(" GZIP "), "gzip")
  assert_eq(
    @moonotel.content_type_for_protocol("http/json"),
    "application/json",
  )
}

///|
test "facade_reexports_otlp_user_agent_and_size_failures" {
  assert_eq(
    @moonotel.default_user_agent(),
    "OTel-OTLP-Exporter-MoonBit/" + @moonotel.SDK_VERSION,
  )
  match
    @moonotel.request_size_limit_failure(
      @moonotel.OTLP_DEFAULT_MAX_REQUEST_SIZE,
    ) {
    @moonotel.ExportResult::ExportFailure(message) =>
      assert_eq(message, "OTLP request body exceeds the 64 MiB limit")
    @moonotel.ExportResult::ExportSuccess =>
      fail("expected a request size failure")
  }
  match @moonotel.request_size_limit_failure(1024) {
    @moonotel.ExportResult::ExportFailure(message) =>
      assert_eq(message, "OTLP request body exceeds the 1024-byte limit")
    @moonotel.ExportResult::ExportSuccess =>
      fail("expected a request size failure")
  }
  match
    @moonotel.response_size_limit_failure(
      @moonotel.OTLP_DEFAULT_MAX_RESPONSE_SIZE,
    ) {
    @moonotel.ExportResult::ExportFailure(message) =>
      assert_eq(message, "OTLP response body exceeds the 4 MiB limit")
    @moonotel.ExportResult::ExportSuccess =>
      fail("expected a response size failure")
  }
  match @moonotel.response_size_limit_failure(2048) {
    @moonotel.ExportResult::ExportFailure(message) =>
      assert_eq(message, "OTLP response body exceeds the 2048-byte limit")
    @moonotel.ExportResult::ExportSuccess =>
      fail("expected a response size failure")
  }
}
