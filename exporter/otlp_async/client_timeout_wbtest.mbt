// Whitebox coverage for the overall-deadline helpers and the retry backoff
// cap. The timeout clamp matters only for deadlines beyond the `Int32` range
// accepted by `@async.with_timeout`; the backoff cap keeps a large retry
// count from producing an unbounded delay.

///|
test "remaining_timeout_millis_clamps_expired_and_large_deadlines" {
  assert_eq(remaining_timeout_millis(0UL), 0)
  assert_eq(remaining_timeout_millis(0xFFFFFFFFFFFFFFFFUL), 2147483647)
}

///|
test "export_timeout_failure_includes_the_last_retryable_error" {
  match export_timeout_failure("") {
    @sdk.ExportFailure(message) => assert_eq(message, "OTLP export timed out")
    @sdk.ExportSuccess => fail("expected a timeout failure")
  }
  match export_timeout_failure("HTTP 503") {
    @sdk.ExportFailure(message) => {
      assert_true(message.contains("OTLP export timed out"))
      assert_true(message.contains("HTTP 503"))
    }
    @sdk.ExportSuccess => fail("expected a timeout failure")
  }
}

///|
test "retry_backoff_caps_positive_jitter_at_five_seconds" {
  // At attempt 21 the base has long reached 5000ms and the deterministic
  // jitter is positive, so the result must be clamped to the five-second cap.
  assert_eq(retry_backoff_millis(21), 5000)
}

///|
fn timeout_export_span() -> @sdk.SpanData {
  {
    name: "timeout",
    span_context: @api.span_context(
      @api.bytes_from_hex("4bf92f359d1e75b7618a2d1f3c4e5a6b").unwrap(),
      @api.bytes_from_hex("00f067aa0ba902b7").unwrap(),
      1,
    ),
    parent_span_id: [],
    parent_is_remote: None,
    kind: @api.SpanKind::Internal,
    start_time_unix_nano: 1L,
    end_time_unix_nano: 2L,
    attributes: Map([]),
    events: [],
    links: [],
    dropped_attributes_count: 0,
    dropped_events_count: 0,
    dropped_links_count: 0,
    status: @api.StatusCode::Unset,
    status_description: "",
    resource: @sdk.ResourceAttributes::new(Map([])),
    scope_name: "timeout",
    scope_version: "",
    scope_schema_url: "",
    scope_attributes: Map([], capacity=1),
  }
}

///|
async test "timeout on the only attempt is reported as a timeout" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        @async.sleep(500)
        conn.send_response(200, "OK")
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      timeout_millis=100,
      max_retries=0,
    )
    let exporter = OtlpHttpAsyncExporter::new(config)
    match exporter.export_batch([timeout_export_span()]) {
      @sdk.ExportFailure(message) =>
        assert_true(message.contains("OTLP export timed out"))
      @sdk.ExportSuccess => fail("expected a timeout failure")
    }
  }
}

///|
async test "overall timeout bounds the wait between retries" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let requests : Ref[Int32] = Ref(0)
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        requests.val = requests.val + 1
        let headers : @http.Headers = Map([
          (@http.CaseInsensitiveString("retry-after"), "60"),
        ])
        conn.send_response(503, "Service Unavailable", extra_headers=headers)
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      timeout_millis=500,
      max_retries=3,
    )
    let exporter = OtlpHttpAsyncExporter::new(config)
    match exporter.export_batch([timeout_export_span()]) {
      @sdk.ExportFailure(message) => {
        assert_true(message.contains("OTLP export timed out"))
        assert_true(message.contains("HTTP status 503"))
      }
      @sdk.ExportSuccess => fail("expected a timeout failure")
    }
    assert_eq(requests.val, 1)
  }
}

///|
test "export_deadline_is_absent_only_when_timeout_is_disabled" {
  let disabled = @otlp.OtlpHttpConfig::new(timeout_millis=0)
  assert_true(export_deadline(disabled) is None)
  let enabled = @otlp.OtlpHttpConfig::new(timeout_millis=250)
  match export_deadline(enabled) {
    Some(deadline) => assert_true(deadline > @env.now())
    None => fail("expected an export deadline")
  }
}

///|
async test "expired_deadline_skips_compression_before_sending" {
  let config = @otlp.OtlpHttpConfig::new(
    endpoint="http://127.0.0.1:1",
    timeout_millis=100,
  )
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  match
    send_prepared_trace_body(config, b"payload", true, headers, 1024, Some(0UL)) {
    @sdk.ExportFailure(message) => assert_eq(message, "OTLP export timed out")
    @sdk.ExportSuccess => fail("expected a timeout failure")
  }
}
