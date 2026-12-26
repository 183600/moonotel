///|
async test "async exporter stress concurrent producers and flushes" {
  @async.with_task_group() <| outer => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let bodies : Array[String] = []
    outer.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let text = body.read_all().text()
        bodies.push(text)
        @async.sleep(5)
        conn.send_response(200, "OK")
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      protocol=@otlp.OTLP_HTTP_JSON_PROTOCOL,
      timeout_millis=5000,
    )
    let total : Ref[Int32] = Ref(0)
    let dropped : Ref[UInt64] = Ref(0UL)
    @async.with_task_group() <| group => {
      let exporter = @async_runtime.OtlpHttpAsyncSpanExporter::new(
        config,
        group,
        max_queue_size=4,
      )
      let provider = @sdk.TracerProviderSdk::new(service_name="stress-marker").with_span_processor(
        @sdk.SimpleSpanProcessor::new(exporter),
      )
      let mut remaining = 3
      for p in 0..<3 {
        group.spawn_bg(no_wait=true) <| () => {
          let tracer = provider.get_tracer("stress-\{p}")
          for i in 0..<20 {
            tracer.start_root_span("seq-\{p}-\{i}").end()
            total.val = total.val + 1
            @async.sleep(2)
          }
          remaining = remaining - 1
        }
      }
      for _ in 0..<2 {
        group.spawn_bg(no_wait=true) <| () => {
          while remaining > 0 {
            @async.with_timeout(5000, () => exporter.flush())
            @async.sleep(1)
          }
        }
      }
      while remaining > 0 {
        @async.sleep(1)
      }
      @async.with_timeout(10000, () => exporter.flush())
      assert_eq(exporter.export_failures(), 0)
      dropped.val = exporter.dropped_batches()
    }
    assert_true(bodies.length() >= 1)
    let joined = bodies.join("")
    let mut missing = 0
    for p in 0..<3 {
      for i in 0..<20 {
        let name = "\"" + "seq-\{p}-\{i}" + "\""
        let mut count = 0
        let mut rest = joined[:]
        while rest.find(name) is Some(at) {
          count = count + 1
          rest = rest[at + name.length():]
        }
        if count == 0 {
          missing = missing + 1
        } else if count > 1 {
          fail("duplicate span \{name}: \{count}")
        }
      }
    }
    assert_eq(missing.to_uint64(), dropped.val)
  }
}
