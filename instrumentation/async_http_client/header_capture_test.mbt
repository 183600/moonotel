// Integration tests for opt-in HTTP header capture on client spans.
//
// All env-driven checks live in a single async test: the async test driver
// runs tests concurrently, so several tests mutating the same environment
// variables could observe each other's updates.

// Perform one instrumented request against a raw loopback server and return
// the exported client span data.

///|
async fn captured_client_span(
  tracer : @sdk.Tracer,
  exporter : RecordingExporter,
  request_headers : Map[String, String],
  request_body? : &@io.Data,
  received_content_length? : Ref[String?],
  response_cookies? : Array[@http.Cookie],
  response_body? : String,
) -> @sdk.SpanData {
  @async.with_task_group() <| group => {
    let server = @http.Server(@socket.Addr::parse("127.0.0.1:0"))
    let port = server.addr.port()
    group.spawn_bg(no_wait=true) <| () => {
      server.run_forever() <| ((request, body, connection) => {
        let _ = body.read_all()
        match received_content_length {
          Some(received) =>
            received.val = request.headers.get(
              @http.CaseInsensitiveString("content-length"),
            )
          None => ()
        }
        let headers : @http.Headers = Map([
          (@http.CaseInsensitiveString("X-Reply"), "captured"),
        ])
        connection.send_response(
          200,
          "OK",
          extra_headers=headers,
          cookies=response_cookies.unwrap_or([]),
        )
        match response_body {
          Some(text) => {
            connection.write(text)
            connection.end_response()
          }
          None => ()
        }
      })
    }
    let url = "http://127.0.0.1:\{port}/capture"
    let (response, _body) = match request_body {
      Some(body) =>
        @async_http_client.post(
          url,
          body,
          headers=request_headers,
          tracer~,
          context=@context.Context::root(),
        )
      None =>
        @async_http_client.get(
          url,
          headers=request_headers,
          tracer~,
          context=@context.Context::root(),
        )
    }
    assert_eq(response.code, 200)
  }
  assert_eq(exporter.spans.val.length(), 1)
  exporter.spans.val[0]
}

///|
async test "client header capture follows the configured environment" {
  @env.unset_env_var(@http_header_capture.ENV_CLIENT_REQUEST_HEADERS)
  @env.unset_env_var(@http_header_capture.ENV_CLIENT_RESPONSE_HEADERS)
  @env.unset_env_var(@http_header_capture.ENV_SANITIZE_FIELDS)
  defer {
    @env.unset_env_var(@http_header_capture.ENV_CLIENT_REQUEST_HEADERS)
    @env.unset_env_var(@http_header_capture.ENV_CLIENT_RESPONSE_HEADERS)
    @env.unset_env_var(@http_header_capture.ENV_SANITIZE_FIELDS)
  }
  // Header capture is disabled by default.
  let (tracer, exporter) = test_tracer("client-header-capture")
  let data = captured_client_span(tracer, exporter, {
    "X-Custom": "request-value",
  })
  assert_eq(data.attributes.get("http.request.header.x-custom"), None)
  assert_eq(data.attributes.get("http.response.header.x-reply"), None)
  // Configured request and response headers are captured.
  @env.set_env_var(@http_header_capture.ENV_CLIENT_REQUEST_HEADERS, "X-Custom")
  @env.set_env_var(@http_header_capture.ENV_CLIENT_RESPONSE_HEADERS, "X-Reply")
  let (tracer, exporter) = test_tracer("client-header-capture")
  let data = captured_client_span(tracer, exporter, {
    "X-Custom": "request-value",
  })
  assert_eq(
    data.attributes.get("http.request.header.x-custom"),
    Some(@sdk.StringArrayValue(["request-value"])),
  )
  assert_eq(
    data.attributes.get("http.response.header.x-reply"),
    Some(@sdk.StringArrayValue(["captured"])),
  )
  // The wildcard also captures the injected trace-context headers.
  @env.set_env_var(@http_header_capture.ENV_CLIENT_REQUEST_HEADERS, "*")
  @env.set_env_var(@http_header_capture.ENV_CLIENT_RESPONSE_HEADERS, "*")
  let (tracer, exporter) = test_tracer("client-header-capture")
  let data = captured_client_span(tracer, exporter, {
    "X-One": "1",
    "Bad Header": "dropped",
    "X-CRLF": "a\r\nb",
  })
  assert_eq(
    data.attributes.get("http.request.header.x-one"),
    Some(@sdk.StringArrayValue(["1"])),
  )
  assert_eq(
    data.attributes.get("http.response.header.x-reply"),
    Some(@sdk.StringArrayValue(["captured"])),
  )
  // The transport drops invalid header names and strips CR/LF from values;
  // the capture must show that sanitized wire form.
  assert_eq(data.attributes.get("http.request.header.bad header"), None)
  assert_eq(
    data.attributes.get("http.request.header.x-crlf"),
    Some(@sdk.StringArrayValue(["ab"])),
  )
  // The transport adds Accept-Encoding to a request that does not set one.
  match data.attributes.get("http.request.header.accept-encoding") {
    Some(@sdk.StringArrayValue(values)) => {
      assert_eq(values.length(), 1)
      assert_true(values[0].contains("gzip"))
    }
    _ => fail("expected the transport Accept-Encoding header to be captured")
  }
  // A caller-supplied Accept-Encoding is forwarded as-is; the transport default
  // must not be added alongside it.
  let (tracer, exporter) = test_tracer("client-header-capture")
  let data = captured_client_span(tracer, exporter, {
    "Accept-Encoding": "identity",
  })
  assert_eq(
    data.attributes.get("http.request.header.accept-encoding"),
    Some(@sdk.StringArrayValue(["identity"])),
  )
  match data.attributes.get("http.request.header.traceparent") {
    Some(@sdk.StringArrayValue(values)) => assert_eq(values.length(), 1)
    _ => fail("expected the injected traceparent header to be captured")
  }
  // The HTTP client adds `Host` and `User-Agent` to the header map itself, so
  // the wildcard must see those actually-sent headers too.
  match data.attributes.get("http.request.header.host") {
    Some(@sdk.StringArrayValue(values)) => {
      assert_eq(values.length(), 1)
      assert_true(values[0].contains("127.0.0.1"))
    }
    _ => fail("expected the Host header added by the client to be captured")
  }
  match data.attributes.get("http.request.header.user-agent") {
    Some(@sdk.StringArrayValue(values)) => assert_eq(values.length(), 1)
    _ =>
      fail("expected the User-Agent header added by the client to be captured")
  }
  // A caller-supplied Content-Length is written by the transport, which also
  // drops the caller's Transfer-Encoding. Capture must show that fixed-length
  // form instead of the chunked framing used for unknown-length bodies.
  let (tracer, exporter) = test_tracer("client-header-capture")
  let received_content_length : Ref[String?] = Ref(None)
  let data = captured_client_span(
    tracer,
    exporter,
    { "Content-Length": "7", "Transfer-Encoding": "gzip" },
    request_body="payload",
    received_content_length~,
  )
  assert_eq(received_content_length.val, Some("7"))
  assert_eq(
    data.attributes.get("http.request.header.content-length"),
    Some(@sdk.StringArrayValue(["7"])),
  )
  assert_eq(data.attributes.get("http.request.header.transfer-encoding"), None)
  // Without Content-Length the transport frames the body with chunked
  // encoding, even when the caller attempted to set Transfer-Encoding.
  let (tracer, exporter) = test_tracer("client-header-capture")
  let data = captured_client_span(
    tracer,
    exporter,
    { "Transfer-Encoding": "gzip" },
    request_body="payload",
  )
  assert_eq(
    data.attributes.get("http.request.header.transfer-encoding"),
    Some(@sdk.StringArrayValue(["chunked"])),
  )
  // An unusable Content-Length is ignored, so the transport falls back to
  // chunked framing instead of aborting the request.
  let (tracer, exporter) = test_tracer("client-header-capture")
  let received_content_length : Ref[String?] = Ref(None)
  let data = captured_client_span(
    tracer,
    exporter,
    { "Content-Length": "not-a-number" },
    request_body="payload",
    received_content_length~,
  )
  assert_eq(received_content_length.val, None)
  assert_eq(data.attributes.get("http.request.header.content-length"), None)
  assert_eq(
    data.attributes.get("http.request.header.transfer-encoding"),
    Some(@sdk.StringArrayValue(["chunked"])),
  )
  // A captured header must not consume an attribute slot reserved for the
  // required response status or `user_agent.original`. The initial attributes,
  // status and user agent occupy eleven slots; limit eleven leaves no room for
  // optional captured headers.
  @env.unset_env_var(@http_header_capture.ENV_CLIENT_REQUEST_HEADERS)
  @env.set_env_var(@http_header_capture.ENV_CLIENT_RESPONSE_HEADERS, "X-Reply")
  let (tracer, exporter) = test_tracer(
    "client-header-capture",
    attribute_count_limit=11,
  )
  let data = captured_client_span(tracer, exporter, {})
  assert_eq(
    data.attributes.get(@sdk.HTTP_RESPONSE_STATUS_CODE),
    Some(@sdk.IntValue(200)),
  )
  assert_eq(
    data.attributes.get(@sdk.USER_AGENT_ORIGINAL),
    Some(@sdk.StringValue("moonbit-http-client/1.1")),
  )
  assert_eq(data.attributes.get("http.response.header.x-reply"), None)
  @env.set_env_var(@http_header_capture.ENV_CLIENT_REQUEST_HEADERS, "X-Custom")
  @env.set_env_var(@http_header_capture.ENV_CLIENT_RESPONSE_HEADERS, "X-Reply")
  let (tracer, exporter) = test_tracer(
    "client-header-capture",
    attribute_count_limit=11,
  )
  let data = captured_client_span(tracer, exporter, {
    "X-Custom": "request-value",
  })
  assert_eq(
    data.attributes.get(@sdk.HTTP_RESPONSE_STATUS_CODE),
    Some(@sdk.IntValue(200)),
  )
  assert_eq(
    data.attributes.get(@sdk.USER_AGENT_ORIGINAL),
    Some(@sdk.StringValue("moonbit-http-client/1.1")),
  )
  assert_eq(data.attributes.get("http.request.header.x-custom"), None)
  @env.set_env_var(@http_header_capture.ENV_CLIENT_REQUEST_HEADERS, "X-Custom")
  @env.set_env_var(@http_header_capture.ENV_CLIENT_RESPONSE_HEADERS, "X-Reply")
  let (tracer, exporter) = test_tracer(
    "client-header-capture",
    attribute_count_limit=12,
  )
  let data = captured_client_span(tracer, exporter, {
    "X-Custom": "request-value",
  })
  assert_eq(
    data.attributes.get(@sdk.HTTP_RESPONSE_STATUS_CODE),
    Some(@sdk.IntValue(200)),
  )
  assert_eq(
    data.attributes.get(@sdk.USER_AGENT_ORIGINAL),
    Some(@sdk.StringValue("moonbit-http-client/1.1")),
  )
  assert_eq(
    data.attributes.get("http.request.header.x-custom"),
    Some(@sdk.StringArrayValue(["request-value"])),
  )
  assert_eq(data.attributes.get("http.response.header.x-reply"), None)
  let response_cookies : Array[@http.Cookie] = [
    @http.Cookie::Cookie(
      "session",
      "abc",
      path="/app",
      expires_raw="Sun, 06 Nov 1994 08:49:37 GMT",
      max_age=60L,
      domain="example.com",
      secure=true,
      http_only=true,
      extensions=["SameSite=Lax"],
    ),
    @http.Cookie::Cookie("theme", "dark"),
  ]
  @env.unset_env_var(@http_header_capture.ENV_CLIENT_RESPONSE_HEADERS)
  let (tracer, exporter) = test_tracer("client-header-capture")
  let data = captured_client_span(tracer, exporter, {}, response_cookies~)
  assert_eq(data.attributes.get("http.response.header.set-cookie"), None)
  @env.set_env_var(
    @http_header_capture.ENV_CLIENT_RESPONSE_HEADERS,
    "Set-Cookie",
  )
  let (tracer, exporter) = test_tracer("client-header-capture")
  let data = captured_client_span(tracer, exporter, {}, response_cookies~)
  assert_eq(
    data.attributes.get("http.response.header.set-cookie"),
    Some(
      @sdk.StringArrayValue([
        "session=abc; Path=/app; Expires=Sun, 06 Nov 1994 08:49:37 GMT; Max-Age=60; Domain=example.com; Secure; HttpOnly; SameSite=Lax",
        "theme=dark",
      ]),
    ),
  )
  @env.set_env_var(@http_header_capture.ENV_CLIENT_RESPONSE_HEADERS, "*")
  let (tracer, exporter) = test_tracer("client-header-capture")
  let data = captured_client_span(tracer, exporter, {}, response_cookies~)
  assert_eq(
    data.attributes.get("http.response.header.set-cookie"),
    Some(
      @sdk.StringArrayValue([
        "session=abc; Path=/app; Expires=Sun, 06 Nov 1994 08:49:37 GMT; Max-Age=60; Domain=example.com; Secure; HttpOnly; SameSite=Lax",
        "theme=dark",
      ]),
    ),
  )
  @env.set_env_var(
    @http_header_capture.ENV_CLIENT_RESPONSE_HEADERS,
    "Set-Cookie",
  )
  @env.set_env_var(@http_header_capture.ENV_SANITIZE_FIELDS, "Set-Cookie")
  let (tracer, exporter) = test_tracer("client-header-capture")
  let data = captured_client_span(tracer, exporter, {}, response_cookies~)
  assert_eq(
    data.attributes.get("http.response.header.set-cookie"),
    Some(@sdk.StringArrayValue(["[REDACTED]", "[REDACTED]"])),
  )
  @env.unset_env_var(@http_header_capture.ENV_CLIENT_REQUEST_HEADERS)
  @env.set_env_var(@http_header_capture.ENV_CLIENT_RESPONSE_HEADERS, "X-Reply")
  @env.unset_env_var(@http_header_capture.ENV_SANITIZE_FIELDS)
  let (tracer, exporter) = test_tracer(
    "client-header-capture",
    attribute_count_limit=12,
  )
  let data = captured_client_span(tracer, exporter, {}, response_body="hello!")
  assert_eq(
    data.attributes.get(@sdk.HTTP_RESPONSE_STATUS_CODE),
    Some(@sdk.IntValue(200)),
  )
  assert_eq(
    data.attributes.get(@sdk.USER_AGENT_ORIGINAL),
    Some(@sdk.StringValue("moonbit-http-client/1.1")),
  )
  assert_eq(
    data.attributes.get(@sdk.HTTP_RESPONSE_BODY_SIZE),
    Some(@sdk.IntValue(6)),
  )
  assert_eq(data.attributes.get("http.response.header.x-reply"), None)
  // A connection that fails before the HTTP client can mutate its header map
  // must still capture the `Host` and default `User-Agent` the transport would
  // have written. The Host value always comes from the URL authority, not a
  // caller-supplied Host header.
  @env.set_env_var(@http_header_capture.ENV_CLIENT_REQUEST_HEADERS, "*")
  @env.unset_env_var(@http_header_capture.ENV_CLIENT_RESPONSE_HEADERS)
  @env.unset_env_var(@http_header_capture.ENV_SANITIZE_FIELDS)
  let (tracer, exporter) = test_tracer("client-header-capture-failed-connect")
  let failed = try {
    let _ = @async_http_client.get(
      "http://127.0.0.1:0/fail",
      headers={ "Host": "caller.example" },
      tracer~,
      context=@context.Context::root(),
    )
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(exporter.spans.val.length(), 1)
  let data = exporter.spans.val[0]
  assert_eq(
    data.attributes.get(@sdk.USER_AGENT_ORIGINAL),
    Some(@sdk.StringValue("moonbit-http-client/1.1")),
  )
  assert_eq(
    data.attributes.get("http.request.header.host"),
    Some(@sdk.StringArrayValue(["127.0.0.1:0"])),
  )
  assert_eq(
    data.attributes.get("http.request.header.user-agent"),
    Some(@sdk.StringArrayValue(["moonbit-http-client/1.1"])),
  )
  // A caller-supplied User-Agent is already in the map before connecting and
  // is preserved; the transport still replaces the caller's Host.
  let (tracer, exporter) = test_tracer("client-header-capture-failed-connect")
  let failed = try {
    let _ = @async_http_client.get(
      "http://127.0.0.1:0/fail",
      headers={ "Host": "caller.example", "User-Agent": "custom-agent" },
      tracer~,
      context=@context.Context::root(),
    )
    false
  } catch {
    _ => true
  }
  assert_true(failed)
  assert_eq(exporter.spans.val.length(), 1)
  let data = exporter.spans.val[0]
  assert_eq(
    data.attributes.get(@sdk.USER_AGENT_ORIGINAL),
    Some(@sdk.StringValue("custom-agent")),
  )
  assert_eq(
    data.attributes.get("http.request.header.host"),
    Some(@sdk.StringArrayValue(["127.0.0.1:0"])),
  )
  assert_eq(
    data.attributes.get("http.request.header.user-agent"),
    Some(@sdk.StringArrayValue(["custom-agent"])),
  )
}
