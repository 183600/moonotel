// The server instrumentation must use the process-wide tracer provider when
// the caller does not pass a tracer explicitly.

///|
struct DefaultTracerRecordingExporter {
  spans : Ref[Array[@sdk.SpanData]]
}

///|
pub impl @sdk.SpanExporter for DefaultTracerRecordingExporter with fn export_spans(
  self,
  spans,
) {
  for data in spans {
    self.spans.val.push(data)
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for DefaultTracerRecordingExporter with fn shutdown(
  self,
) {
  let _ = self
}

///|
fn find_exported_span(
  exporter : DefaultTracerRecordingExporter,
  path : String,
) -> @sdk.SpanData? {
  for data in exporter.spans.val {
    if data.attributes.get(@sdk.URL_PATH) == Some(@sdk.StringValue(path)) {
      return Some(data)
    }
  }
  None
}

///|
async test "run_server entry points use the global tracer provider by default" {
  @sdk.shutdown_global_tracer_provider()
  defer @sdk.shutdown_global_tracer_provider()
  let exporter : DefaultTracerRecordingExporter = { spans: Ref([]), }
  let processor : &@sdk.SpanProcessor = @sdk.SimpleSpanProcessor::new(exporter)
  let provider = @sdk.TracerProviderSdk::new(
    service_name="default-server-tracer",
  ).with_span_processor(processor)
  @sdk.set_global_tracer_provider(provider)
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      @async_http_server.run_server_on(server, call => {
        call.respond(200, body="ok")
      })
    }
    let (response, body) = @http.get("http://127.0.0.1:\{port}/default-tracer")
    assert_eq(response.code, 200)
    assert_eq(body.text(), "ok")
    let client_server = @socket.TcpServer(@socket.Addr::parse("127.0.0.1:0"))
    let client_port = client_server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      @async_http_server.run_server_with_client_address_on(client_server, call => {
        call.respond(200, body="ok")
      })
    }
    let connection = @socket.Tcp::connect(
      @socket.Addr::parse("127.0.0.1:\{client_port}"),
    )
    let peer_port = connection.addr().port()
    connection.write(
      "GET /default-client-address-tracer HTTP/1.1\r\nHost: 127.0.0.1:\{client_port}\r\nConnection: close\r\n\r\n",
    )
    let _ = connection.read_all()
    connection.close()
    @async.sleep(50)
    // Other tests in this package may also be running against the global
    // provider concurrently, so select the span for each request instead of
    // assuming the exporter only saw those spans.
    let data = find_exported_span(exporter, "/default-tracer").unwrap()
    assert_eq(data.name, "GET")
    assert_eq(data.kind, @api.SpanKind::Server)
    assert_eq(
      data.attributes.get(@sdk.URL_PATH),
      Some(@sdk.StringValue("/default-tracer")),
    )
    assert_eq(
      data.attributes.get(@sdk.HTTP_RESPONSE_STATUS_CODE),
      Some(@sdk.IntValue(200)),
    )
    let client_data = find_exported_span(
      exporter, "/default-client-address-tracer",
    ).unwrap()
    assert_eq(client_data.name, "GET")
    assert_eq(client_data.kind, @api.SpanKind::Server)
    assert_eq(
      client_data.attributes.get(@sdk.CLIENT_ADDRESS),
      Some(@sdk.StringValue("127.0.0.1")),
    )
    assert_eq(
      client_data.attributes.get(@sdk.CLIENT_PORT),
      Some(@sdk.IntValue(peer_port.to_int64())),
    )
    assert_eq(
      client_data.attributes.get(@sdk.HTTP_RESPONSE_STATUS_CODE),
      Some(@sdk.IntValue(200)),
    )
  }
}
