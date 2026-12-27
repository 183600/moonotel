// The async transport enforces the response size limit while reading instead
// of buffering the whole body first. This keeps a large or gzip-expanded
// response from being fully materialized before it is rejected.

///|
async test "response size limit is enforced before the body ends" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        conn.send_response(200, "OK")
        conn.write(b"ab")
        conn.flush()
        // Keep the response open: the export must reject the over-limit body
        // without waiting for the rest of it or for the response to finish.
        @async.sleep(5000)
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      timeout_millis=5000,
      max_retries=0,
    )
    let result = @otlp_async.export_spans(
      config,
      [test_span_data()],
      max_response_size=1,
    )
    match result {
      @sdk.ExportFailure(message) => assert_true(message.contains("1-byte"))
      @sdk.ExportSuccess => fail("expected a response size-limit failure")
    }
  }
}

///|
async test "response size limit accepts a body of exactly the limit" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        conn.send_response(200, "OK")
        conn.write(b"{}")
        conn.end_response()
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      protocol=@otlp.OTLP_HTTP_JSON_PROTOCOL,
    )
    let result = @otlp_async.export_spans(
      config,
      [test_span_data()],
      max_response_size=2,
    )
    assert_true(result.is_success())
  }
}

///|
async test "large response bodies are buffered incrementally" {
  let response_text = "{}" + " ".repeat(131071)
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        conn.send_response(200, "OK")
        conn.write(@utf8.encode(response_text))
        conn.end_response()
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      protocol=@otlp.OTLP_HTTP_JSON_PROTOCOL,
    )
    let result = @otlp_async.export_spans(
      config,
      [test_span_data()],
      max_response_size=response_text.length(),
    )
    assert_true(result.is_success())
  }
}

///|
async fn gzip_response_body(data : Bytes) -> Bytes {
  let reader = @io.MemoryReader() <| w => {
    let encoder = @gzip.Encoder(w)
    encoder.write(data)
    encoder.end()
  }
  defer reader.close()
  reader.read_all().binary()
}

///|
async test "non-200 2xx success bodies are not subject to the response limit" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        conn.send_response(202, "Accepted")
        conn.write(b"ab")
        conn.flush()
        // The client must report success without reading this body.
        @async.sleep(5000)
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      timeout_millis=5000,
      max_retries=0,
    )
    let result = @otlp_async.export_spans(
      config,
      [test_span_data()],
      max_response_size=1,
    )
    assert_true(result.is_success())
  }
}

///|
async test "response size limit applies to retryable error bodies" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let requests : Ref[Int32] = Ref(0)
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        requests.val = requests.val + 1
        conn.send_response(503, "Service Unavailable")
        conn.write(b"ab")
        conn.flush()
        // Keep the error response open to prove the limit is enforced while
        // reading, without waiting for the rest of the body.
        @async.sleep(5000)
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      timeout_millis=5000,
      max_retries=2,
    )
    let result = @otlp_async.export_spans(
      config,
      [test_span_data()],
      max_response_size=1,
    )
    match result {
      @sdk.ExportFailure(message) => assert_true(message.contains("1-byte"))
      @sdk.ExportSuccess => fail("expected a response size-limit failure")
    }
    assert_eq(requests.val, 1)
  }
}

///|
async test "an in-limit error body keeps its status failure" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        conn.send_response(400, "Bad Request")
        conn.write(b"ab")
        conn.end_response()
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      max_retries=0,
    )
    let result = @otlp_async.export_spans(
      config,
      [test_span_data()],
      max_response_size=2,
    )
    match result {
      @sdk.ExportFailure(message) => {
        assert_true(message.contains("400"))
        assert_false(message.contains("byte"))
      }
      @sdk.ExportSuccess => fail("expected an HTTP status failure")
    }
  }
}

///|
async test "response size limit applies after gzip decompression" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      let compressed = gzip_response_body(b"{}")
      let headers : @http.Headers = Map([
        (@http.CaseInsensitiveString("content-encoding"), "gzip"),
      ])
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        conn.send_response(200, "OK", extra_headers=headers)
        conn.write(compressed)
        conn.end_response()
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      protocol=@otlp.OTLP_HTTP_JSON_PROTOCOL,
    )
    let result = @otlp_async.export_spans(
      config,
      [test_span_data()],
      max_response_size=1,
    )
    match result {
      @sdk.ExportFailure(message) => assert_true(message.contains("1-byte"))
      @sdk.ExportSuccess => fail("expected a decompressed size-limit failure")
    }
  }
}

///|
async test "truncated permanent error body is not retried" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let requests : Ref[Int32] = Ref(0)
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        requests.val = requests.val + 1
        let headers : @http.Headers = Map([
          (@http.CaseInsensitiveString("content-length"), "100"),
        ])
        conn.send_response(400, "Bad Request", extra_headers=headers)
        conn.write("hello")
        conn.flush()
        conn.close()
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      max_retries=3,
    )
    let result = @otlp_async.export_spans(config, [test_span_data()])
    match result {
      @sdk.ExportFailure(message) => assert_true(message.contains("400"))
      @sdk.ExportSuccess => fail("expected an HTTP status failure")
    }
    assert_eq(requests.val, 1)
  }
}

///|
async test "truncated success body is still retried as a transport failure" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let requests : Ref[Int32] = Ref(0)
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        requests.val = requests.val + 1
        if requests.val == 1 {
          let headers : @http.Headers = Map([
            (@http.CaseInsensitiveString("content-length"), "100"),
          ])
          conn.send_response(200, "OK", extra_headers=headers)
          conn.write("hello")
          conn.flush()
          conn.close()
        } else {
          conn.send_response(200, "OK")
        }
      })
    }
    let config = @otlp.OtlpHttpConfig::new(
      endpoint="http://127.0.0.1:\{port}",
      max_retries=2,
    )
    let result = @otlp_async.export_spans(config, [test_span_data()])
    assert_true(result.is_success())
    assert_eq(requests.val, 2)
  }
}
