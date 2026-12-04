// A URL may legally carry userinfo. The async HTTP transport cannot use it as
// part of the host, so the client helper removes it before connecting while
// recording the semantic-conventions redacted form in span attributes.

///|
async test "client strips userinfo from the transport url" {
  let (tracer, exporter) = test_tracer("client-userinfo-url")
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let host : Ref[String] = Ref("")
    let path : Ref[String] = Ref("")
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((request, _body, conn) => {
        host.val = request.headers
          .get(@http.CaseInsensitiveString("host"))
          .unwrap_or("")
        path.val = request.path
        conn.send_response(200, "OK")
      })
    }
    let url = "http://user:pass@127.0.0.1:\{port}/userinfo"
    let (response, _body) = @async_http_client.get(
      url,
      tracer~,
      context=@context.Context::root(),
    )
    assert_eq(response.code, 200)
    assert_eq(host.val, "127.0.0.1:\{port}")
    assert_eq(path.val, "/userinfo")
    assert_eq(exporter.spans.val.length(), 1)
    let data = exporter.spans.val[0]
    assert_eq(
      data.attributes.get(@sdk.URL_FULL),
      Some(
        @sdk.StringValue("http://REDACTED:REDACTED@127.0.0.1:\{port}/userinfo"),
      ),
    )
    assert_eq(
      data.attributes.get(@sdk.SERVER_ADDRESS),
      Some(@sdk.StringValue("127.0.0.1")),
    )
    assert_eq(
      data.attributes.get(@sdk.SERVER_PORT),
      Some(@sdk.IntValue(port.to_int64())),
    )
  }
}
