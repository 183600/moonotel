// `OtlpHttpConfig::with_endpoint_override` replaces the base endpoint and
// clears the signal-specific endpoint. A blank or omitted value leaves the
// config unchanged, including any signal-specific endpoint. The receiver is
// never mutated because the helper returns a new config.

///|
test "with_endpoint_override_replaces_and_clears_the_traces_endpoint" {
  let config = @otlp.OtlpHttpConfig::new(
    endpoint="http://generic:4318",
    traces_endpoint="http://specific:4318/custom/traces",
  )
  let overridden = config.with_endpoint_override(
    endpoint="  http://override:4318/base  ",
  )
  assert_eq(overridden.endpoint, "http://override:4318/base")
  assert_eq(overridden.traces_endpoint, None)
  assert_eq(overridden.traces_url(), "http://override:4318/base/v1/traces")
  assert_eq(config.endpoint, "http://generic:4318")
  assert_eq(config.traces_endpoint, Some("http://specific:4318/custom/traces"))
}

///|
test "with_endpoint_override_blank_value_keeps_the_traces_endpoint" {
  let config = @otlp.OtlpHttpConfig::new(
    endpoint="http://generic:4318",
    traces_endpoint="http://specific:4318/custom/traces",
  )
  for endpoint in ["", " ", "\t"] {
    let unchanged = config.with_endpoint_override(endpoint~)
    assert_eq(unchanged.endpoint, "http://generic:4318")
    assert_eq(
      unchanged.traces_endpoint,
      Some("http://specific:4318/custom/traces"),
    )
    assert_eq(unchanged.traces_url(), "http://specific:4318/custom/traces")
  }
  let omitted = config.with_endpoint_override()
  assert_eq(omitted.endpoint, "http://generic:4318")
  assert_eq(omitted.traces_endpoint, Some("http://specific:4318/custom/traces"))
}

///|
test "with_endpoint_override_isolates_headers_from_the_original" {
  let config = @otlp.OtlpHttpConfig::new(
    endpoint="http://generic:4318",
    headers=Map([("authorization", "Bearer token")]),
  )
  let overridden = config.with_endpoint_override(
    endpoint="http://override:4318",
  )
  overridden.headers.set("authorization", "changed")
  overridden.headers.set("x-added-later", "1")
  assert_eq(config.headers.get("authorization"), Some("Bearer token"))
  assert_eq(config.headers.get("x-added-later"), None)
  let unchanged = config.with_endpoint_override(endpoint=" ")
  unchanged.headers.set("authorization", "changed")
  unchanged.headers.set("x-added-later", "1")
  assert_eq(config.headers.get("authorization"), Some("Bearer token"))
  assert_eq(config.headers.get("x-added-later"), None)
  config.headers.set("x-original-later", "1")
  assert_eq(overridden.headers.get("x-original-later"), None)
  assert_eq(unchanged.headers.get("x-original-later"), None)
}

///|
test "effective_max_retries_normalizes_directly_assembled_configs" {
  let negative : @otlp.OtlpHttpConfig = {
    endpoint: "http://collector:4318",
    traces_endpoint: None,
    headers: Map([]),
    timeout_millis: 10000,
    compression: "none",
    protocol: @otlp.OTLP_HTTP_PROTOBUF_PROTOCOL,
    max_retries: -5,
  }
  assert_eq(negative.effective_max_retries(), 0)
  assert_eq(@otlp.OtlpHttpConfig::new(max_retries=0).effective_max_retries(), 0)
  assert_eq(@otlp.OtlpHttpConfig::new(max_retries=7).effective_max_retries(), 7)
}
