// A run of trailing slashes on a base endpoint is collapsed at the join with
// the signal path, and extra slashes after a complete signal path do not cause
// `/v1/traces` to be appended again.

///|
test "repeated trailing slashes before the signal path are collapsed" {
  assert_eq(
    @otlp.OtlpHttpConfig::new(endpoint="http://collector:4318//").traces_url(),
    "http://collector:4318/v1/traces",
  )
  assert_eq(
    @otlp.OtlpHttpConfig::new(
      endpoint="http://collector:4318/base///?tenant=acme#section",
    ).traces_url(),
    "http://collector:4318/base/v1/traces?tenant=acme#section",
  )
  assert_eq(
    @otlp.OtlpHttpConfig::new(endpoint="//collector:4318//").traces_url(),
    "//collector:4318/v1/traces",
  )
  assert_eq(
    @otlp.OtlpHttpConfig::new(endpoint="/base//").traces_url(),
    "/base/v1/traces",
  )
}

///|
test "trailing slashes with an empty authority preserve the URL prefix" {
  assert_eq(
    @otlp.OtlpHttpConfig::new(endpoint="http:///").traces_url(),
    "http:///v1/traces",
  )
  assert_eq(
    @otlp.OtlpHttpConfig::new(endpoint="http:////?tenant=acme#section").traces_url(),
    "http:///v1/traces?tenant=acme#section",
  )
  assert_eq(
    @otlp.OtlpHttpConfig::new(endpoint="///").traces_url(),
    "///v1/traces",
  )
}

///|
test "extra trailing slashes after a signal path do not append it again" {
  assert_eq(
    @otlp.OtlpHttpConfig::new(endpoint="http://collector:4318/v1/traces//").traces_url(),
    "http://collector:4318/v1/traces//",
  )
  assert_eq(
    @otlp.OtlpHttpConfig::new(
      endpoint="http://collector:4318/v1/traces///?tenant=acme",
    ).traces_url(),
    "http://collector:4318/v1/traces///?tenant=acme",
  )
}
