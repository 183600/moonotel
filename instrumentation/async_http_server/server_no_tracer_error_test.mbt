// A handler exception without an active tracer must still be re-raised, and
// the server must continue accepting requests afterwards.

///|
#derive(@debug.Debug)
suberror NoTracerHandlerBoom {
  NoTracerHandlerBoom(String)
}

///|
async test "handler errors without a tracer are re-raised and the server continues" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    let raised : Ref[Bool] = Ref(false)
    group.spawn_bg(no_wait=true) <| () => {
      @async_http_server.run_server_on(
        server,
        call => {
          if call.path() == "/raise" {
            raised.val = true
            raise NoTracerHandlerBoom("boom")
          }
          call.respond(200, body="ok")
        },
        allow_failure=true,
      )
    }
    let failed = try {
      let (_response, _body) = @http.get("http://127.0.0.1:\{port}/raise")
      false
    } catch {
      _ => true
    }
    assert_true(failed)
    assert_true(raised.val)
    let (response, body) = @http.get("http://127.0.0.1:\{port}/ok")
    assert_eq(response.code, 200)
    assert_eq(body.text(), "ok")
  }
}
