// White-box tests for request-target path/query splitting. Fragments are not
// part of the path or query components, even though they are not normally
// sent in an HTTP request target.

///|
test "split_path_query_drops_fragment_before_query" {
  assert_eq(
    split_path_query("http://example.com/items?q=1#frag"),
    ("/items", "q=1"),
  )
  assert_eq(
    split_path_query("https://example.com/items?q=1#frag"),
    ("/items", "q=1"),
  )
  assert_eq(split_path_query("/items?q=1#frag"), ("/items", "q=1"))
  assert_eq(split_path_query("/items#frag"), ("/items", ""))
  assert_eq(split_path_query("http://example.com/items#frag"), ("/items", ""))
  assert_eq(split_path_query("http://example.com#frag"), ("/", ""))
  assert_eq(split_path_query("#frag"), ("/", ""))
}

///|
test "split_path_query_drops_fragment_without_a_query" {
  assert_eq(split_path_query("/items?#frag"), ("/items", ""))
  assert_eq(split_path_query("http://example.com/?#frag"), ("/", ""))
  assert_eq(split_path_query("http://example.com?q=1#frag"), ("/", "q=1"))
}

///|
test "split_path_query_handles_absolute_uris_without_authority" {
  assert_eq(split_path_query("http:/items?q=1#frag"), ("/items", "q=1"))
  assert_eq(split_path_query("https:/items#frag"), ("/items", ""))
  assert_eq(split_path_query("ftp:/items"), ("/items", ""))
  assert_eq(split_path_query("http:?q=1"), ("/", "q=1"))
  assert_eq(split_path_query("http:"), ("/", ""))
  // A schemeless host with an unparsable port is not an authority-less URI.
  assert_eq(
    split_path_query("example.com:not-a-port/x"),
    ("example.com:not-a-port/x", ""),
  )
}

///|
async test "ServerCall::path and query lazily split a missing path_query" {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      run_server_on(server, call => {
        call.path_query = None
        assert_eq(call.path_query, None)
        assert_eq(call.path(), "/lazy")
        assert_eq(call.path_query, Some(("/lazy", "q=1")))
        assert_eq(call.query(), "q=1")
        call.respond(200, body="ok")
      })
    }
    let (response, body) = @http.get("http://127.0.0.1:\{port}/lazy?q=1")
    assert_eq(response.code, 200)
    assert_eq(body.text(), "ok")
  }
}
