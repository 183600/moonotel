// Blackbox tests for SpanSdk::record_exception.

///|
struct ExceptionRecordingExporter {
  spans : Array[@sdk.SpanData]
}

///|
pub impl @sdk.SpanExporter for ExceptionRecordingExporter with fn export_spans(
  self,
  spans,
) {
  for span in spans {
    self.spans.push(span)
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ExceptionRecordingExporter with fn shutdown(self) {
  let _ = self
}

///|
#derive(@debug.Debug)
suberror TestError {
  TestError(String)
}

///|
fn exception_test_setup(
  sampler : @sdk.Sampler,
) -> (@sdk.SpanSdk, ExceptionRecordingExporter) {
  let exporter : ExceptionRecordingExporter = { spans: [], }
  let provider = @sdk.TracerProviderSdk::new(service_name="svc")
    .with_span_processor(@sdk.SimpleSpanProcessor::new(exporter))
    .with_sampler(sampler)
  (provider.get_tracer("t").start_root_span("op"), exporter)
}

///|
test "record_exception adds an exception event" {
  let (span, exporter) = exception_test_setup(@sdk.Sampler::always_on())
  span.record_exception(TestError("boom"), time_unix_nano=123L)
  span.end(end_time_unix_nano=200L)
  assert_eq(exporter.spans.length(), 1)
  let data = exporter.spans[0]
  assert_eq(data.events.length(), 1)
  assert_eq(data.events[0].name, "exception")
  assert_eq(data.events[0].time_unix_nano, 123L)
  match data.events[0].attributes.get(@sdk.EXCEPTION_MESSAGE) {
    Some(@sdk.StringValue(message)) => assert_true(message.contains("boom"))
    _ => fail("exception.message attribute is missing")
  }
  match data.events[0].attributes.get(@sdk.EXCEPTION_TYPE) {
    Some(@sdk.StringValue(type_name)) =>
      assert_true(type_name.contains("TestError"))
    _ => fail("exception.type attribute is missing")
  }
}

///|
test "record_exception honours the exception_type override" {
  let (span, exporter) = exception_test_setup(@sdk.Sampler::always_on())
  span.record_exception(TestError("boom"), exception_type="custom.Type")
  span.end()
  let data = exporter.spans[0]
  assert_eq(
    data.events[0].attributes.get(@sdk.EXCEPTION_TYPE),
    Some(@sdk.StringValue("custom.Type")),
  )
}

///|
test "record_exception records additional attributes" {
  let (span, exporter) = exception_test_setup(@sdk.Sampler::always_on())
  let extra : Map[String, @sdk.AttributeValue] = Map([
    ("http.status_code", @sdk.IntValue(500)),
  ])
  span.record_exception(TestError("boom"), attributes=extra)
  span.end()
  let data = exporter.spans[0]
  assert_eq(
    data.events[0].attributes.get("http.status_code"),
    Some(@sdk.IntValue(500)),
  )
  match data.events[0].attributes.get(@sdk.EXCEPTION_TYPE) {
    Some(@sdk.StringValue(type_name)) =>
      assert_true(type_name.contains("TestError"))
    _ => fail("exception.type attribute is missing")
  }
}

///|
test "record_exception additional attributes take precedence" {
  let (span, exporter) = exception_test_setup(@sdk.Sampler::always_on())
  let extra : Map[String, @sdk.AttributeValue] = Map([
    (@sdk.EXCEPTION_MESSAGE, @sdk.StringValue("overridden")),
  ])
  span.record_exception(TestError("boom"), attributes=extra)
  span.end()
  let data = exporter.spans[0]
  assert_eq(
    data.events[0].attributes.get(@sdk.EXCEPTION_MESSAGE),
    Some(@sdk.StringValue("overridden")),
  )
}

///|
test "record_exception is ignored on non-recording spans" {
  let (span, exporter) = exception_test_setup(@sdk.Sampler::always_off())
  assert_false(span.is_recording())
  span.record_exception(TestError("boom"))
  span.end()
  assert_eq(span.events().length(), 0)
  assert_eq(exporter.spans.length(), 0)
}

///|
test "record_exception is ignored after the span ends" {
  let (span, exporter) = exception_test_setup(@sdk.Sampler::always_on())
  span.end(end_time_unix_nano=100L)
  span.record_exception(TestError("late"))
  assert_eq(span.events().length(), 0)
  let data = exporter.spans[0]
  assert_eq(data.events.length(), 0)
}

///|
test "record_exception records an explicit stacktrace" {
  let (span, exporter) = exception_test_setup(@sdk.Sampler::always_on())
  span.record_exception(
    TestError("boom"),
    stacktrace="at handler (main.mbt:10)",
  )
  span.end()
  let data = exporter.spans[0]
  assert_eq(
    data.events[0].attributes.get(@sdk.EXCEPTION_STACKTRACE),
    Some(@sdk.StringValue("at handler (main.mbt:10)")),
  )
}

///|
test "record_exception omits a missing stacktrace" {
  let (span, exporter) = exception_test_setup(@sdk.Sampler::always_on())
  span.record_exception(TestError("boom"))
  span.end()
  let data = exporter.spans[0]
  assert_eq(data.events[0].attributes.get(@sdk.EXCEPTION_STACKTRACE), None)
}

///|
test "record_exception additional attributes override the stacktrace" {
  let (span, exporter) = exception_test_setup(@sdk.Sampler::always_on())
  let extra : Map[String, @sdk.AttributeValue] = Map([
    (@sdk.EXCEPTION_STACKTRACE, @sdk.StringValue("override")),
  ])
  span.record_exception(
    TestError("boom"),
    stacktrace="original",
    attributes=extra,
  )
  span.end()
  let data = exporter.spans[0]
  assert_eq(
    data.events[0].attributes.get(@sdk.EXCEPTION_STACKTRACE),
    Some(@sdk.StringValue("override")),
  )
}

///|
test "record_exception records the escaped flag only when true" {
  let (span, exporter) = exception_test_setup(@sdk.Sampler::always_on())
  span.record_exception(TestError("boom"))
  span.end()
  let plain = exporter.spans[0]
  assert_eq(plain.events[0].attributes.get(@sdk.EXCEPTION_ESCAPED), None)
  let (escaped_span, escaped_exporter) = exception_test_setup(
    @sdk.Sampler::always_on(),
  )
  escaped_span.record_exception(TestError("boom"), escaped=true)
  escaped_span.end()
  let escaped = escaped_exporter.spans[0]
  assert_eq(
    escaped.events[0].attributes.get(@sdk.EXCEPTION_ESCAPED),
    Some(@sdk.BoolValue(true)),
  )
}
