// White-box regression test: coalescing queued batches must not append spans
// to the caller's `first` array, which may still be observed by user code.

///|
async test "export_available keeps the caller's first batch unchanged" {
  @async.with_task_group() <| outer => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    outer.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        conn.send_response(200, "OK")
      })
    }
    let config = @otlp.OtlpHttpConfig::new(endpoint="http://127.0.0.1:\{port}")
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
    let first = Array::make(1, split_probe_span("first"))
    let queued = Array::make(1, split_probe_span("queued"))
    let _ = queue.try_put((1UL, queued)) catch { _ => false }
    let _ = exporter.export_available(0UL, first)
    assert_eq(first.length(), 1)
    assert_eq(first[0].name, "first")
  }
}

///|
async test "async exporter snapshots input batch before caller clears array" {
  @async.with_task_group() <| outer => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let bodies : Array[String] = []
    outer.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        bodies.push(body.read_all().text())
        conn.send_response(200, "OK")
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      protocol=@otlp.OTLP_HTTP_JSON_PROTOCOL,
    )
    @async.with_task_group() <| group => {
      let exporter = OtlpHttpAsyncSpanExporter::new(config, group)
      let spans = [split_probe_span("original-array-span")]
      assert_true(exporter.export_spans(spans).is_success())
      spans.clear()
      @async.with_timeout(5000, () => exporter.flush())
    }
    assert_eq(bodies.length(), 1)
    assert_true(bodies[0].contains("original-array-span"))
  }
}

///|
async test "async exporter snapshots mutable span payloads before caller mutates" {
  @async.with_task_group() <| outer => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let bodies : Array[String] = []
    outer.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        bodies.push(body.read_all().text())
        conn.send_response(200, "OK")
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      protocol=@otlp.OTLP_HTTP_JSON_PROTOCOL,
    )
    @async.with_task_group() <| group => {
      let exporter = OtlpHttpAsyncSpanExporter::new(config, group)
      let link_context = @api.span_context(
        @api.bytes_from_hex("0102030405060708090a0b0c0d0e0f10").unwrap(),
        @api.bytes_from_hex("1112131415161718").unwrap(),
        @api.TRACE_FLAGS_SAMPLED,
      )
      let data : @sdk.SpanData = {
        ..split_probe_span("original-span-name"),
        parent_span_id: @api.bytes_from_hex("1112131415161718").unwrap(),
        attributes: Map([("k", @sdk.StringArrayValue(["original-attr"]))]),
        events: [
          {
            name: "original-event",
            time_unix_nano: 3L,
            attributes: Map([
              ("e", @sdk.StringArrayValue(["original-event-attr"])),
            ]),
            dropped_attributes_count: 0,
          },
        ],
        links: [
          @sdk.SpanLink::new(
            link_context,
            attributes=Map([
              ("l", @sdk.StringArrayValue(["original-link-attr"])),
            ]),
          ),
        ],
        resource: @sdk.ResourceAttributes::new(
          Map([("service.name", @sdk.StringValue("original-resource"))]),
        ),
        scope_attributes: Map([
          ("s", @sdk.StringArrayValue(["original-scope-attr"])),
        ]),
      }
      let spans : Array[@sdk.SpanData] = [data]
      assert_true(exporter.export_spans(spans).is_success())
      let caller = spans[0]
      caller.parent_span_id[0] = 99
      caller.attributes.set("injected", @sdk.StringValue("mutated-attr"))
      match caller.attributes.get("k") {
        Some(@sdk.StringArrayValue(items)) => items.push("mutated-array-attr")
        _ => abort("expected a string array attribute")
      }
      caller.events[0] = { ..caller.events[0], name: "mutated-event", }
      match caller.events[0].attributes.get("e") {
        Some(@sdk.StringArrayValue(items)) => items.push("mutated-event-attr")
        _ => abort("expected a string array attribute")
      }
      caller.links[0].attributes.set(
        "injected",
        @sdk.StringValue("mutated-link-attr"),
      )
      match caller.links[0].attributes.get("l") {
        Some(@sdk.StringArrayValue(items)) =>
          items.push("mutated-link-array-attr")
        _ => abort("expected a string array attribute")
      }
      caller.resource.set("injected", @sdk.StringValue("mutated-resource"))
      caller.scope_attributes.set("injected", @sdk.StringValue("mutated-scope"))
      spans[0] = { ..caller, name: "mutated-span-name", }
      @async.with_timeout(5000, () => exporter.flush())
    }
    assert_eq(bodies.length(), 1)
    let body = bodies[0]
    assert_true(body.contains("original-span-name"))
    assert_true(body.contains("original-attr"))
    assert_true(body.contains("original-event"))
    assert_true(body.contains("original-link-attr"))
    assert_true(body.contains("original-resource"))
    assert_true(body.contains("original-scope-attr"))
    assert_true(body.contains("1112131415161718"))
    assert_false(body.contains("mutated"))
    assert_false(body.contains("injected"))
  }
}
