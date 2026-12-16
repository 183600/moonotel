// White-box regression test for splitting oversized queued batches in
// `OtlpHttpAsyncSpanExporter::export_available`: a batch that is split while
// filling a request must be re-split when its remainder exceeds the
// per-request limit, so no OTLP request ever carries more than
// `MAX_EXPORT_SPANS` spans.

///|
fn split_probe_span(name : String) -> @sdk.SpanData {
  {
    name,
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
    attributes: Map([], capacity=1),
    events: [],
    links: [],
    dropped_attributes_count: 0,
    dropped_events_count: 0,
    dropped_links_count: 0,
    status: @api.StatusCode::Unset,
    status_description: "",
    resource: @sdk.ResourceAttributes::new(Map([], capacity=1)),
    scope_name: "scope",
    scope_version: "",
    scope_schema_url: "",
    scope_attributes: Map([], capacity=1),
  }
}

///|
fn count_encoded_spans(body : String) -> Int32 {
  let needle = "\"traceId\""
  let mut count = 0
  let mut rest = body[:]
  while true {
    match rest.find(needle) {
      Some(at) => {
        count = count + 1
        rest = rest[at + needle.length():]
      }
      None => break
    }
  }
  count
}

///|
async test "oversized queued batch is re-split after a partial fill" {
  @async.with_task_group() <| outer => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let spans_per_request : Array[Int32] = []
    outer.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        spans_per_request.push(count_encoded_spans(body.read_all().text()))
        conn.send_response(200, "OK")
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      protocol=@otlp.OTLP_HTTP_JSON_PROTOCOL,
    )
    let queue : @aqueue.Queue[(UInt64, Array[@sdk.SpanData])] = @aqueue.Queue(
      kind=@aqueue.DiscardOldest(4),
    )
    let exporter : OtlpHttpAsyncSpanExporter = {
      exporter: @otlp_async.OtlpHttpAsyncExporter::new(config),
      queue,
      shutdown_called: false,
      dropped: 0,
      failures: 0,
      active_sends: 0,
      accepted_batches: 0,
      completed_batches: 0,
      completed_prefix: 0,
      outstanding_batches: Map([]),
      deferred_batch: None,
      send_finished: @cond_var.Cond(),
    }
    // The first batch takes one slot, so 511 spans of the queued 1025 fit in
    // the same request and 514 are left over: the remainder exceeds the
    // per-request limit and must be split again.
    let queued : Array[@sdk.SpanData] = Array::make(
      1025,
      split_probe_span("queued"),
    )
    let _ = queue.try_put((1UL, queued)) catch { _ => false }
    let _ = exporter.export_available(0UL, [split_probe_span("first")])
    assert_eq(spans_per_request.length(), 3)
    assert_eq(spans_per_request[0], 512)
    assert_eq(spans_per_request[1], 512)
    assert_eq(spans_per_request[2], 2)
  }
}

///|
async test "exact multiple oversized batch stops after complete splits" {
  @async.with_task_group() <| outer => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let spans_per_request : Array[Int32] = []
    outer.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        spans_per_request.push(count_encoded_spans(body.read_all().text()))
        conn.send_response(200, "OK")
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      protocol=@otlp.OTLP_HTTP_JSON_PROTOCOL,
    )
    let queue : @aqueue.Queue[(UInt64, Array[@sdk.SpanData])] = @aqueue.Queue(
      kind=@aqueue.DiscardOldest(4),
    )
    let exporter : OtlpHttpAsyncSpanExporter = {
      exporter: @otlp_async.OtlpHttpAsyncExporter::new(config),
      queue,
      shutdown_called: false,
      dropped: 0,
      failures: 0,
      active_sends: 0,
      accepted_batches: 0,
      completed_batches: 0,
      completed_prefix: 0,
      outstanding_batches: Map([]),
      deferred_batch: None,
      send_finished: @cond_var.Cond(),
    }
    // Exactly two full requests; the loop must stop instead of sending an
    // empty third request.
    let first : Array[@sdk.SpanData] = Array::make(
      1024,
      split_probe_span("first"),
    )
    let _ = exporter.export_available(0UL, first)
    assert_eq(spans_per_request.length(), 2)
    assert_eq(spans_per_request[0], 512)
    assert_eq(spans_per_request[1], 512)
  }
}

///|
async test "flush limit leaves later batches queued" {
  @async.with_task_group() <| outer => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let spans_per_request : Array[Int32] = []
    outer.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        spans_per_request.push(count_encoded_spans(body.read_all().text()))
        conn.send_response(200, "OK")
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      protocol=@otlp.OTLP_HTTP_JSON_PROTOCOL,
    )
    let queue : @aqueue.Queue[(UInt64, Array[@sdk.SpanData])] = @aqueue.Queue(
      kind=@aqueue.DiscardOldest(4),
    )
    let exporter : OtlpHttpAsyncSpanExporter = {
      exporter: @otlp_async.OtlpHttpAsyncExporter::new(config),
      queue,
      shutdown_called: false,
      dropped: 0,
      failures: 0,
      active_sends: 0,
      accepted_batches: 0,
      completed_batches: 0,
      completed_prefix: 0,
      outstanding_batches: Map([]),
      deferred_batch: None,
      send_finished: @cond_var.Cond(),
    }
    let _ = queue.try_put((1UL, [split_probe_span("within")])) catch {
      _ => false
    }
    let _ = queue.try_put((2UL, [split_probe_span("later")])) catch {
      _ => false
    }
    let processed = exporter.export_available(
      0UL,
      [split_probe_span("first")],
      limit_sequence=2UL,
    )
    assert_eq(processed.length(), 2)
    assert_eq(spans_per_request.length(), 1)
    assert_eq(spans_per_request[0], 2)
    // The batch accepted after the flush watermark must stay queued.
    match queue.try_get() {
      Some((sequence, batch)) => {
        assert_eq(sequence, 2UL)
        assert_eq(batch.length(), 1)
        assert_eq(batch[0].name, "later")
      }
      None => fail("a batch beyond the flush limit must not be consumed")
    }
    match exporter.deferred_batch {
      Some(_) => fail("a requeued batch must not stay in deferred_batch")
      None => ()
    }
  }
}

///|
async test "requeued batch stays ahead of batches behind the flush limit" {
  let queue : @aqueue.Queue[(UInt64, Array[@sdk.SpanData])] = @aqueue.Queue(
    kind=@aqueue.DiscardOldest(4),
  )
  let exporter : OtlpHttpAsyncSpanExporter = {
    exporter: @otlp_async.OtlpHttpAsyncExporter::new(
      @otlp.OtlpHttpConfig::new(endpoint="http://127.0.0.1:1"),
    ),
    queue,
    shutdown_called: false,
    dropped: 0,
    failures: 0,
    active_sends: 0,
    accepted_batches: 3,
    completed_batches: 0,
    completed_prefix: 0,
    outstanding_batches: Map([(0UL, ()), (1UL, ()), (2UL, ())]),
    deferred_batch: None,
    send_finished: @cond_var.Cond(),
  }
  let _ = queue.try_put((1UL, [split_probe_span("first")])) catch {
    _ => false
  }
  let _ = queue.try_put((2UL, [split_probe_span("second")])) catch {
    _ => false
  }
  exporter.drain_until(1UL)
  match queue.try_get() {
    Some((sequence, batch)) => {
      assert_eq(sequence, 1UL)
      assert_eq(batch[0].name, "first")
    }
    None => fail("the requeued batch must remain in the queue")
  }
  match queue.try_get() {
    Some((sequence, batch)) => {
      assert_eq(sequence, 2UL)
      assert_eq(batch[0].name, "second")
    }
    None => fail("the batch behind the requeued one must remain queued")
  }
}
