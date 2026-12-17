// A handler can respond and then fail. The required error.type attribute must
// still have a slot reserved ahead of optional captured headers.

///|
#derive(@debug.Debug)
suberror PostRespondBoom {
  PostRespondBoom(String)
}

///|
async test "server error.type survives optional header capture after respond" {
  @env.set_env_var(@http_header_capture.ENV_SERVER_REQUEST_HEADERS, "X-Custom")
  @env.set_env_var(@http_header_capture.ENV_SERVER_RESPONSE_HEADERS, "X-Reply")
  defer {
    @env.unset_env_var(@http_header_capture.ENV_SERVER_REQUEST_HEADERS)
    @env.unset_env_var(@http_header_capture.ENV_SERVER_RESPONSE_HEADERS)
  }
  let (tracer, exporter) = header_capture_tracer(attribute_count_limit=16)
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      @async_http_server.run_server_on(
        server,
        call => {
          call.respond(200, body="ok", headers={ "X-Reply": "captured" })
          raise PostRespondBoom("boom")
        },
        tracer~,
        allow_failure=true,
      )
    }
    let _ = try {
      let _ = @http.get("http://127.0.0.1:\{port}/post-respond", headers={
        "X-Custom": "request-value",
      })
      ()
    } catch {
      _ => ()
    }
    @async.sleep(50)
  }
  assert_eq(exporter.spans.val.length(), 1)
  let data = exporter.spans.val[0]
  assert_eq(
    data.attributes.get(@sdk.HTTP_RESPONSE_STATUS_CODE),
    Some(@sdk.IntValue(200)),
  )
  assert_true(data.attributes.contains(@sdk.ERROR_TYPE))
  assert_eq(data.attributes.get("http.request.header.x-custom"), None)
  assert_eq(data.attributes.get("http.response.header.x-reply"), None)
}
