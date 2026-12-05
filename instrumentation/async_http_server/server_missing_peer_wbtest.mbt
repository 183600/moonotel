// `initial_server_attributes` must distinguish the immediate TCP peer from a
// proxy-advertised client. When the peer address is unavailable, no
// `network.peer.*` or fallback `client.*` attributes may be fabricated, and a
// forwarded address without a port must not borrow the peer's port.

///|
fn request_with_path_and_host(path : String, host : String) -> @http.Request {
  {
    meth: @http.RequestMethod::Get,
    path,
    headers: ows_header_map([("Host", host)]),
  }
}

///|
test "initial_server_attributes omits peer and client without a peer address" {
  let request = request_with_path_and_host("/items?q=1", "example.com")
  let attributes = initial_server_attributes(
    request,
    ("/items", "q=1"),
    None,
    None,
  )
  assert_eq(attributes.get(@sdk.NETWORK_PEER_ADDRESS), None)
  assert_eq(attributes.get(@sdk.NETWORK_PEER_PORT), None)
  assert_eq(attributes.get(@sdk.CLIENT_ADDRESS), None)
  assert_eq(attributes.get(@sdk.CLIENT_PORT), None)
}

///|
test "initial_server_attributes records a forwarded client without a peer" {
  let request : @http.Request = {
    meth: @http.RequestMethod::Get,
    path: "/items",
    headers: ows_header_map([
      ("Host", "example.com"),
      ("X-Forwarded-For", "203.0.113.9:4711"),
    ]),
  }
  let attributes = initial_server_attributes(
    request,
    ("/items", ""),
    None,
    None,
  )
  assert_eq(
    attributes.get(@sdk.CLIENT_ADDRESS),
    Some(@sdk.StringValue("203.0.113.9")),
  )
  assert_eq(attributes.get(@sdk.CLIENT_PORT), Some(@sdk.IntValue(4711)))
  assert_eq(attributes.get(@sdk.NETWORK_PEER_ADDRESS), None)
  assert_eq(attributes.get(@sdk.NETWORK_PEER_PORT), None)
}

///|
test "initial_server_attributes omits a missing peer port" {
  let request = request_with_path_and_host("/items", "example.com")
  let attributes = initial_server_attributes(
    request,
    ("/items", ""),
    Some("127.0.0.1"),
    None,
  )
  assert_eq(
    attributes.get(@sdk.NETWORK_PEER_ADDRESS),
    Some(@sdk.StringValue("127.0.0.1")),
  )
  assert_eq(attributes.get(@sdk.NETWORK_PEER_PORT), None)
  assert_eq(
    attributes.get(@sdk.CLIENT_ADDRESS),
    Some(@sdk.StringValue("127.0.0.1")),
  )
  assert_eq(attributes.get(@sdk.CLIENT_PORT), None)
}

///|
test "initial_server_attributes does not reuse the peer port for a forwarded client" {
  let request : @http.Request = {
    meth: @http.RequestMethod::Get,
    path: "/items",
    headers: ows_header_map([
      ("Host", "example.com"),
      ("Forwarded", "for=203.0.113.9"),
    ]),
  }
  let attributes = initial_server_attributes(
    request,
    ("/items", ""),
    Some("127.0.0.1"),
    Some(4321),
  )
  assert_eq(
    attributes.get(@sdk.CLIENT_ADDRESS),
    Some(@sdk.StringValue("203.0.113.9")),
  )
  assert_eq(attributes.get(@sdk.CLIENT_PORT), None)
  assert_eq(
    attributes.get(@sdk.NETWORK_PEER_ADDRESS),
    Some(@sdk.StringValue("127.0.0.1")),
  )
  assert_eq(attributes.get(@sdk.NETWORK_PEER_PORT), Some(@sdk.IntValue(4321)))
}
