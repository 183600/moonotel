// Tests for the HTTP body size semantic-convention attributes recorded by the
// client instrumentation.

///|
struct BodySizeRecordingExporter {
  spans : Ref[Array[@sdk.SpanData]]
}

///|
pub impl @sdk.SpanExporter for BodySizeRecordingExporter with fn export_spans(
  self,
  spans,
) {
  for data in spans {
    self.spans.val.push(data)
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for BodySizeRecordingExporter with fn shutdown(self) {
  let _ = self
}

///|
fn body_size_tracer(scope : String) -> (@sdk.Tracer, BodySizeRecordingExporter) {
  let exporter : BodySizeRecordingExporter = { spans: Ref([]), }
  let processor : &@sdk.SpanProcessor = @sdk.SimpleSpanProcessor::new(exporter)
  let provider = @sdk.TracerProviderSdk::new(service_name="body-size-test").with_span_processor(
    processor,
  )
  (provider.get_tracer(scope), exporter)
}

///|
async test "client span records request and response body sizes" {
  let (tracer, exporter) = body_size_tracer("client-body-size")
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, body, conn) => {
        let _ = body.read_all()
        conn.send_response(200, "OK")
        conn.write("hello!")
        conn.end_response()
      })
    }
    let (response, body) = @async_http_client.post(
      "http://127.0.0.1:\{port}/items",
      "payload",
      tracer~,
    )
    assert_eq(response.code, 200)
    assert_eq(body.text(), "hello!")
    assert_eq(exporter.spans.val.length(), 1)
    let data = exporter.spans.val[0]
    assert_eq(
      data.attributes.get(@sdk.HTTP_REQUEST_BODY_SIZE),
      Some(@sdk.IntValue(7)),
    )
    assert_eq(
      data.attributes.get(@sdk.HTTP_RESPONSE_BODY_SIZE),
      Some(@sdk.IntValue(6)),
    )
  }
}

///|
async test "client span records the declared response content length" {
  let (tracer, exporter) = body_size_tracer("client-body-size-declared")
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, _body, conn) => {
        conn.send_response(200, "OK", extra_headers={ "Content-Length": "5" })
        conn.write("hello")
        conn.end_response()
      })
    }
    let (response, body) = @async_http_client.get(
      "http://127.0.0.1:\{port}/declared",
      tracer~,
    )
    assert_eq(response.code, 200)
    assert_eq(body.text(), "hello")
    assert_eq(exporter.spans.val.length(), 1)
    let data = exporter.spans.val[0]
    assert_eq(
      data.attributes.get(@sdk.HTTP_RESPONSE_BODY_SIZE),
      Some(@sdk.IntValue(5)),
    )
  }
}

///|
async test "client span records a HEAD response content length" {
  let (tracer, exporter) = body_size_tracer("client-body-size-head")
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((request, _body, conn) => {
        assert_eq(request.meth, @http.RequestMethod::Head)
        conn.send_response(200, "OK", extra_headers={ "Content-Length": "42" })
      })
    }
    let (response, body) = @async_http_client.head(
      "http://127.0.0.1:\{port}/head",
      tracer~,
    )
    assert_eq(response.code, 200)
    assert_eq(body.text(), "")
    assert_eq(exporter.spans.val.length(), 1)
    let data = exporter.spans.val[0]
    assert_eq(
      data.attributes.get(@sdk.HTTP_RESPONSE_BODY_SIZE),
      Some(@sdk.IntValue(42)),
    )
  }
}

///|
async test "client span omits body sizes when both bodies are empty" {
  let (tracer, exporter) = body_size_tracer("client-body-size-empty")
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, _body, conn) => {
        conn.send_response(200, "OK")
      })
    }
    let (response, _body) = @async_http_client.get(
      "http://127.0.0.1:\{port}/empty",
      tracer~,
    )
    assert_eq(response.code, 200)
    assert_eq(exporter.spans.val.length(), 1)
    let data = exporter.spans.val[0]
    assert_eq(data.attributes.get(@sdk.HTTP_REQUEST_BODY_SIZE), None)
    assert_eq(data.attributes.get(@sdk.HTTP_RESPONSE_BODY_SIZE), None)
  }
}

///|
async test "client span omits unknown compressed response body size" {
  let (tracer, exporter) = body_size_tracer("client-body-size-gzip")
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, _body, conn) => {
        conn.send_response(200, "OK", extra_headers={
          "Content-Encoding": "gzip",
          "Content-Length": "25",
        })
        conn.write(
          Bytes::from_array(
            @api.bytes_from_hex(
              "1f8b08000000000002ffcb48cdc9c9070086a6103605000000",
            )
            .unwrap()
            .map(fn(value) { value.to_byte() }),
          ),
        )
        conn.end_response()
      })
    }
    let (response, body) = @async_http_client.get(
      "http://127.0.0.1:\{port}/gzip",
      tracer~,
    )
    assert_eq(response.code, 200)
    assert_eq(body.text(), "hello")
    assert_eq(exporter.spans.val.length(), 1)
    let data = exporter.spans.val[0]
    assert_eq(data.attributes.get(@sdk.HTTP_RESPONSE_BODY_SIZE), None)
  }
}

///|
async test "client span omits chunked compressed response body size" {
  let (tracer, exporter) = body_size_tracer("client-body-size-gzip-chunked")
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, _body, conn) => {
        conn.send_response(200, "OK", extra_headers={
          "Content-Encoding": "gzip",
        })
        conn.write(
          Bytes::from_array(
            @api.bytes_from_hex(
              "1f8b08000000000002ffcb48cdc9c9070086a6103605000000",
            )
            .unwrap()
            .map(fn(value) { value.to_byte() }),
          ),
        )
        conn.end_response()
      })
    }
    let (response, body) = @async_http_client.get(
      "http://127.0.0.1:\{port}/gzip-chunked",
      tracer~,
    )
    assert_eq(response.code, 200)
    assert_eq(
      response.headers.get(@http.CaseInsensitiveString("transfer-encoding")),
      Some("chunked"),
    )
    assert_eq(body.text(), "hello")
    assert_eq(exporter.spans.val.length(), 1)
    let data = exporter.spans.val[0]
    assert_eq(data.attributes.get(@sdk.HTTP_RESPONSE_BODY_SIZE), None)
  }
}

///|
async test "client span omits compressed body size when Accept-Encoding name is invalid" {
  let (tracer, exporter) = body_size_tracer(
    "client-body-size-gzip-invalid-accept-encoding",
  )
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, _body, conn) => {
        conn.send_response(200, "OK", extra_headers={
          "Content-Encoding": "gzip",
          "Content-Length": "25",
        })
        conn.write(
          Bytes::from_array(
            @api.bytes_from_hex(
              "1f8b08000000000002ffcb48cdc9c9070086a6103605000000",
            )
            .unwrap()
            .map(fn(value) { value.to_byte() }),
          ),
        )
        conn.end_response()
      })
    }
    let (response, body) = @async_http_client.get(
      "http://127.0.0.1:\{port}/gzip-invalid-accept-encoding",
      headers={ "Accept-Encoding ": "gzip" },
      tracer~,
    )
    assert_eq(response.code, 200)
    assert_eq(body.text(), "hello")
    assert_eq(exporter.spans.val.length(), 1)
    let data = exporter.spans.val[0]
    assert_eq(data.attributes.get(@sdk.HTTP_RESPONSE_BODY_SIZE), None)
  }
}

///|
async test "client span records manual compressed response body size" {
  let (tracer, exporter) = body_size_tracer(
    "client-body-size-gzip-chunked-manual",
  )
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, _body, conn) => {
        conn.send_response(200, "OK", extra_headers={
          "Content-Encoding": "gzip",
        })
        conn.write(
          Bytes::from_array(
            @api.bytes_from_hex(
              "1f8b08000000000002ffcb48cdc9c9070086a6103605000000",
            )
            .unwrap()
            .map(fn(value) { value.to_byte() }),
          ),
        )
        conn.end_response()
      })
    }
    let (response, body) = @async_http_client.get(
      "http://127.0.0.1:\{port}/gzip-chunked-manual",
      headers={ "Accept-Encoding": "gzip" },
      tracer~,
    )
    assert_eq(response.code, 200)
    assert_eq(body.binary().length(), 25)
    assert_eq(exporter.spans.val.length(), 1)
    let data = exporter.spans.val[0]
    assert_eq(
      data.attributes.get(@sdk.HTTP_RESPONSE_BODY_SIZE),
      Some(@sdk.IntValue(25)),
    )
  }
}

///|
async test "client span records a close-delimited manual compressed body size" {
  let (tracer, exporter) = body_size_tracer(
    "client-body-size-gzip-close-delimited-manual",
  )
  @async.with_task_group() <| group => {
    let server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg() <| () => {
      defer server.close()
      let (socket, _) = server.accept()
      let conn = @http.ServerConnection::new(socket)
      defer conn.close()
      let _request = conn.read_request()
      conn.enter_passthrough_mode()
      conn.write(
        "HTTP/1.1 200 OK\r\nContent-Encoding: gzip\r\nConnection: close\r\n\r\n",
      )
      conn.write(
        Bytes::from_array(
          @api.bytes_from_hex(
            "1f8b08000000000002ffcb48cdc9c9070086a6103605000000",
          )
          .unwrap()
          .map(fn(value) { value.to_byte() }),
        ),
      )
    }
    let (response, body) = @async_http_client.get(
      "http://127.0.0.1:\{port}/gzip-close-delimited-manual",
      headers={ "Accept-Encoding": "gzip" },
      tracer~,
    )
    assert_eq(response.code, 200)
    assert_eq(body.binary().length(), 25)
    assert_eq(exporter.spans.val.length(), 1)
    let data = exporter.spans.val[0]
    assert_eq(
      data.attributes.get(@sdk.HTTP_RESPONSE_BODY_SIZE),
      Some(@sdk.IntValue(25)),
    )
  }
}

///|
async test "client span omits no-body response content-length sizes" {
  let (tracer, exporter) = body_size_tracer("client-body-size-no-body")
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((request, _body, conn) => {
        let status = if request.path == "/no-content" { 204 } else { 304 }
        conn.send_response(
          status,
          if status == 204 {
            "No Content"
          } else {
            "Not Modified"
          },
          extra_headers={ "Content-Length": "5" },
        )
        conn.end_response()
      })
    }
    for path in ["/no-content", "/not-modified"] {
      let (response, body) = @async_http_client.get(
        "http://127.0.0.1:\{port}\{path}",
        tracer~,
      )
      assert_eq(response.code, if path == "/no-content" { 204 } else { 304 })
      assert_eq(body.text(), "")
    }
    @async.sleep(50)
    assert_eq(exporter.spans.val.length(), 2)
    for data in exporter.spans.val {
      assert_eq(data.attributes.get(@sdk.HTTP_RESPONSE_BODY_SIZE), None)
    }
  }
}

///|
async test "client span omits a 205 response body size" {
  let (tracer, exporter) = body_size_tracer("client-body-size-reset-content")
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((_request, _body, conn) => {
        // A 205 response must not contain content. If a non-compliant server
        // nonetheless sends bytes, the transport reads them, so the
        // instrumentation must suppress the body size by status semantics.
        conn.send_response(205, "Reset Content", extra_headers={
          "Content-Length": "5",
        })
        conn.write("hello")
        conn.end_response()
      })
    }
    let (response, body) = @async_http_client.get(
      "http://127.0.0.1:\{port}/reset-content",
      tracer~,
    )
    assert_eq(response.code, 205)
    assert_eq(body.text(), "hello")
    @async.sleep(50)
    assert_eq(exporter.spans.val.length(), 1)
    let data = exporter.spans.val[0]
    assert_eq(
      data.attributes.get(@sdk.HTTP_RESPONSE_STATUS_CODE),
      Some(@sdk.IntValue(205)),
    )
    assert_eq(data.attributes.get(@sdk.HTTP_RESPONSE_BODY_SIZE), None)
  }
}
