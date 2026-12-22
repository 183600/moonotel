// Tracing instrumentation for `moonbitlang/async/http` client requests.
//
// Every request starts a CLIENT span, injects the current context through the
// process-wide propagator (the W3C `traceparent` header and `baggage` by
// default) so the downstream service can continue the trace, and records the
// stable HTTP semantic-convention attributes. The span ends once the response
// body has been fully read.
//
// When no TracerProvider has been installed (see
// `@sdk.set_global_tracer_provider` / `183600/moonotel` setup) or no tracer is
// passed explicitly, requests are performed untraced.

///|
const INSTRUMENTATION_SCOPE : String = "183600/moonotel/instrumentation/async_http_client"

// Constant semantic-convention attribute values.

///|
let protocol_name_http : @sdk.AttributeValue = @sdk.StringValue("http")

///|
let protocol_version_http_1_1 : @sdk.AttributeValue = @sdk.StringValue("1.1")

///|
let transport_tcp : @sdk.AttributeValue = @sdk.StringValue("tcp")

///|
let method_get : @sdk.AttributeValue = @sdk.StringValue("GET")

///|
let method_head : @sdk.AttributeValue = @sdk.StringValue("HEAD")

///|
let method_post : @sdk.AttributeValue = @sdk.StringValue("POST")

///|
let method_put : @sdk.AttributeValue = @sdk.StringValue("PUT")

///|
let method_delete : @sdk.AttributeValue = @sdk.StringValue("DELETE")

///|
let method_connect : @sdk.AttributeValue = @sdk.StringValue("CONNECT")

///|
let method_options : @sdk.AttributeValue = @sdk.StringValue("OPTIONS")

///|
let method_trace : @sdk.AttributeValue = @sdk.StringValue("TRACE")

///|
let method_patch : @sdk.AttributeValue = @sdk.StringValue("PATCH")

///|
fn method_attribute_value(
  request_method : @http.RequestMethod,
) -> @sdk.AttributeValue {
  match request_method {
    Get => method_get
    Head => method_head
    Post => method_post
    Put => method_put
    Delete => method_delete
    Connect => method_connect
    Options => method_options
    Trace => method_trace
    Patch => method_patch
  }
}

// The tracer derived from the global provider, stored together with the
// provider it was built from. Tracers are immutable; a tracer is derived again
// when the global provider is replaced.

///|
let default_tracer_cache : Ref[(@sdk.TracerProviderSdk, @sdk.Tracer)?] = Ref(
  None,
)

///|
fn default_tracer() -> @sdk.Tracer? {
  match @sdk.global_tracer_provider() {
    Some(provider) => {
      match default_tracer_cache.val {
        Some((cached_provider, tracer)) =>
          if physical_equal(cached_provider, provider) {
            return Some(tracer)
          }
        None => ()
      }
      let tracer = provider.get_tracer(INSTRUMENTATION_SCOPE)
      default_tracer_cache.val = Some((provider, tracer))
      Some(tracer)
    }
    None => {
      if default_tracer_cache.val is Some(_) {
        default_tracer_cache.val = None
      }
      None
    }
  }
}

// Upper-case name of a request method, as required by the semantic
// conventions (`http.request.method`).

///|
pub fn http_method_name(request_method : @http.RequestMethod) -> String {
  match request_method {
    Get => "GET"
    Head => "HEAD"
    Post => "POST"
    Put => "PUT"
    Delete => "DELETE"
    Connect => "CONNECT"
    Options => "OPTIONS"
    Trace => "TRACE"
    Patch => "PATCH"
  }
}

///|
fn parse_port(text : StringView) -> Int32 {
  let len = text.length()
  if len == 0 {
    return -1
  }
  let mut port = 0
  let mut i = 0
  while i < len {
    let code = text.unsafe_get(i).to_int()
    if code < 0x30 || code > 0x39 {
      return -1
    }
    let digit = code - 0x30
    if port > (65535 - digit) / 10 {
      return -1
    }
    port = port * 10 + digit
    i = i + 1
  }
  port
}

///|
fn ascii_to_lower(c : Char) -> Char {
  let code = c.to_int()
  if code >= 65 && code <= 90 {
    (code + 32).unsafe_to_char()
  } else {
    c
  }
}

///|
fn is_scheme_char(c : Char) -> Bool {
  let code = c.to_int()
  (code >= 48 && code <= 57) ||
  (code >= 65 && code <= 90) ||
  (code >= 97 && code <= 122) ||
  c == '+' ||
  c == '-' ||
  c == '.'
}

///|
fn is_alpha(c : Char) -> Bool {
  let code = c.to_int()
  (code >= 65 && code <= 90) || (code >= 97 && code <= 122)
}

// Parse a valid absolute URL scheme. Returns the lower-cased scheme and the
// index just past its `://` separator, or `None` when the text before `://`
// is not a valid scheme. A `://` after an invalid scheme is part of a relative
// URL, not an authority delimiter.

///|
fn parse_url_scheme(url : String) -> (String, Int32?) {
  match url.find("://") {
    Some(index) =>
      if index == 0 {
        ("", None)
      } else {
        let candidate = url[:index]
        if !is_alpha(candidate.unsafe_get(0).unsafe_to_char()) {
          ("", None)
        } else {
          let sb = StringBuilder(capacity=index * 2)
          let mut valid = true
          let mut i = 0
          while i < index {
            let c = candidate.unsafe_get(i).unsafe_to_char()
            if !is_scheme_char(c) {
              valid = false
              break
            }
            sb.write_char(ascii_to_lower(c))
            i = i + 1
          }
          if valid {
            (sb.to_string(), Some(index + 3))
          } else {
            ("", None)
          }
        }
      }
    None => ("", None)
  }
}

// Parse a valid URI scheme followed by a single `:` that does not introduce
// an authority. The scheme is lower-cased. A schemeless `host:port` spelling
// such as `localhost:8080` or an unparsable port keeps its existing authority
// meaning: only a colon followed by `/`, `?`, `#` or the end of the string is
// treated as an authority-less URI scheme separator.
//
// `http:/path`, `https:?q` and `http:` are absolute URIs without an authority,
// not host names. Recognizing the scheme keeps `url.scheme`/`url.path` correct
// while `server.address`/`server.port` remain absent because there is no
// authority.

///|
fn parse_scheme_without_authority(url : String) -> (String, Int32?) {
  let colon = match url.find(":") {
    Some(index) => index
    None => return ("", None)
  }
  if colon == 0 || !is_alpha(url.unsafe_get(0).unsafe_to_char()) {
    return ("", None)
  }
  let after = colon + 1
  if after < url.length() {
    let code = url.unsafe_get(after).to_int()
    if code != 0x2F && code != 0x3F && code != 0x23 {
      return ("", None)
    }
    if code == 0x2F &&
      after + 1 < url.length() &&
      url.unsafe_get(after + 1).to_int() == 0x2F {
      return ("", None)
    }
  }
  let sb = StringBuilder(capacity=colon)
  let mut i = 0
  while i < colon {
    let c = url.unsafe_get(i).unsafe_to_char()
    if !is_scheme_char(c) {
      return ("", None)
    }
    sb.write_char(ascii_to_lower(c))
    i = i + 1
  }
  (sb.to_string(), Some(after))
}

// Split a URL prefix into its lower-cased scheme, the index just past the
// scheme separator, and whether the separator introduced an authority
// (`scheme://authority`). A scheme followed by a bare colon has no authority.

///|
fn parse_url_prefix(url : String) -> (String, Int32?, Bool) {
  let (scheme, scheme_end) = parse_url_scheme(url)
  match scheme_end {
    Some(index) => (scheme, Some(index), true)
    None => {
      let (scheme, colon_end) = parse_scheme_without_authority(url)
      match colon_end {
        Some(index) => (scheme, Some(index), false)
        None => ("", None, false)
      }
    }
  }
}

// The authority of an absolute URL ends at the first `/` (path), `?` (query)
// or `#` (fragment), or at the end of the string.

///|
fn find_authority_end(text : StringView) -> Int32 {
  let len = text.length()
  let mut i = 0
  while i < len {
    let c = text.unsafe_get(i).unsafe_to_char()
    if c == '/' || c == '?' || c == '#' {
      return i
    }
    i = i + 1
  }
  len
}

// Whether a `://` sequence occurs before the end of the would-be authority
// even though the prefix is not a valid scheme. In that case the sequence is
// part of a relative path (or query/fragment), not an authority delimiter,
// matching `split_url_path_query` and `strip_url_userinfo`.

///|
fn has_invalid_scheme_separator(url : String) -> Bool {
  match url.find("://") {
    Some(index) => index < find_authority_end(url[:])
    None => false
  }
}

// The fragment component of a URL, or `None` when there is no `#` or the
// fragment is empty. The semantic conventions omit an empty fragment.

///|
fn url_fragment(url : String) -> String? {
  match url.find("#") {
    Some(index) => {
      let fragment = url[index + 1:]
      if fragment.length() == 0 {
        None
      } else {
        Some(fragment.to_owned())
      }
    }
    None => None
  }
}

// Split the path and query components of a URL. The fragment is dropped and
// the query is returned without its leading `?`. An URL without a path yields
// an empty path; callers apply the semantic conventions default.

///|
fn split_url_path_query(url : String) -> (String, String) {
  // A network-path reference (`//authority/path`) carries an authority even
  // though it has no scheme, so it must be stripped just like an absolute
  // URL's authority. Otherwise `url.path` would include (and leak) userinfo.
  let rest = if url.has_prefix("//") {
    let after_authority = url[2:]
    after_authority[find_authority_end(after_authority):]
  } else {
    let (_, scheme_end, has_authority) = parse_url_prefix(url)
    match scheme_end {
      Some(index) =>
        if has_authority {
          let after_scheme = url[index:]
          after_scheme[find_authority_end(after_scheme):]
        } else {
          url[index:]
        }
      None => url[:]
    }
  }
  let without_fragment = match rest.find("#") {
    Some(index) => rest[:index]
    None => rest
  }
  match without_fragment.find("?") {
    Some(index) =>
      (
        without_fragment[:index].to_owned(),
        without_fragment[index + 1:].to_owned(),
      )
    None => (without_fragment.to_owned(), "")
  }
}

///|
fn is_forbidden_authority_char(code : Int32) -> Bool {
  code == 0x22 ||
  code == 0x3C ||
  code == 0x3E ||
  code == 0x5C ||
  code == 0x5E ||
  code == 0x60 ||
  code == 0x7B ||
  code == 0x7C ||
  code == 0x7D
}

// Whether an authority contains a code unit that cannot appear in a URI
// authority. RFC 3986 excludes whitespace and control characters, and the
// HTTP transport rejects them as well. Reporting such text as a host would
// fabricate `server.*` attributes for a URL that was never sent.

///|
fn has_invalid_authority_char(text : StringView) -> Bool {
  let len = text.length()
  let mut i = 0
  while i < len {
    let code = text.unsafe_get(i).to_int()
    if code <= 0x20 || code >= 0x7F || is_forbidden_authority_char(code) {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn is_hex_code(code : Int32) -> Bool {
  (code >= 0x30 && code <= 0x39) ||
  (code >= 0x41 && code <= 0x46) ||
  (code >= 0x61 && code <= 0x66)
}

///|
fn has_invalid_reg_name_percent(text : StringView) -> Bool {
  let len = text.length()
  let mut i = 0
  while i < len {
    if text.unsafe_get(i).to_int() == 0x25 {
      if i + 2 >= len ||
        !is_hex_code(text.unsafe_get(i + 1).to_int()) ||
        !is_hex_code(text.unsafe_get(i + 2).to_int()) {
        return true
      }
      i = i + 3
    } else {
      i = i + 1
    }
  }
  false
}

///|
fn is_hex_group(text : StringView) -> Bool {
  let len = text.length()
  if len == 0 || len > 4 {
    return false
  }
  let mut i = 0
  while i < len {
    if !is_hex_code(text.unsafe_get(i).to_int()) {
      return false
    }
    i = i + 1
  }
  true
}

///|
fn is_ipv4_octet(text : StringView) -> Bool {
  let len = text.length()
  if len == 0 || len > 3 {
    return false
  }
  if len > 1 && text.unsafe_get(0).to_int() == 0x30 {
    return false
  }
  let mut value = 0
  let mut i = 0
  while i < len {
    let code = text.unsafe_get(i).to_int()
    if code < 0x30 || code > 0x39 {
      return false
    }
    value = value * 10 + (code - 0x30)
    i = i + 1
  }
  value <= 255
}

///|
fn is_ipv4_literal(text : StringView) -> Bool {
  let len = text.length()
  let mut parts = 0
  let mut start = 0
  while start <= len {
    let mut end = start
    while end < len && text.unsafe_get(end).to_int() != 0x2E {
      end = end + 1
    }
    if !is_ipv4_octet(text[start:end]) {
      return false
    }
    parts = parts + 1
    if end == len {
      break
    }
    start = end + 1
  }
  parts == 4
}

///|
fn count_ipv6_side_groups(text : StringView, allow_ipv4_tail : Bool) -> Int32 {
  let len = text.length()
  if len == 0 {
    return 0
  }
  let mut count = 0
  let mut start = 0
  while start <= len {
    let mut end = start
    while end < len && text.unsafe_get(end).to_int() != 0x3A {
      end = end + 1
    }
    let part = text[start:end]
    if part.length() == 0 {
      return -1
    }
    if end == len && allow_ipv4_tail && part.find(".") is Some(_) {
      if !is_ipv4_literal(part) {
        return -1
      }
      count = count + 2
    } else {
      if !is_hex_group(part) {
        return -1
      }
      count = count + 1
    }
    if end == len {
      break
    }
    start = end + 1
  }
  count
}

///|
fn is_valid_ipv6_zone(zone : StringView) -> Bool {
  let len = zone.length()
  if len == 0 {
    return false
  }
  let mut i = 0
  while i < len {
    let code = zone.unsafe_get(i).to_int()
    if (code >= 0x30 && code <= 0x39) ||
      (code >= 0x41 && code <= 0x5A) ||
      (code >= 0x61 && code <= 0x7A) ||
      code == 0x2D ||
      code == 0x2E ||
      code == 0x5F ||
      code == 0x7E {
      i = i + 1
      continue
    }
    if code == 0x25 && i + 2 < len {
      if is_hex_code(zone.unsafe_get(i + 1).to_int()) &&
        is_hex_code(zone.unsafe_get(i + 2).to_int()) {
        i = i + 3
        continue
      }
    }
    return false
  }
  true
}

///|
fn is_ipvfuture_char(code : Int32) -> Bool {
  (code >= 0x30 && code <= 0x39) ||
  (code >= 0x41 && code <= 0x5A) ||
  (code >= 0x61 && code <= 0x7A) ||
  code == 0x2D ||
  code == 0x2E ||
  code == 0x5F ||
  code == 0x7E ||
  code == 0x21 ||
  code == 0x24 ||
  code == 0x26 ||
  code == 0x27 ||
  code == 0x28 ||
  code == 0x29 ||
  code == 0x2A ||
  code == 0x2B ||
  code == 0x2C ||
  code == 0x3B ||
  code == 0x3D ||
  code == 0x3A
}

///|
fn is_ipvfuture_literal(text : StringView) -> Bool {
  let len = text.length()
  if len < 4 {
    return false
  }
  let first = text.unsafe_get(0).to_int()
  if first != 0x76 && first != 0x56 {
    return false
  }
  let dot = match text.find(".") {
    Some(index) => index
    None => return false
  }
  if dot < 2 || dot + 1 >= len {
    return false
  }
  let mut i = 1
  while i < dot {
    if !is_hex_code(text.unsafe_get(i).to_int()) {
      return false
    }
    i = i + 1
  }
  i = dot + 1
  while i < len {
    if !is_ipvfuture_char(text.unsafe_get(i).to_int()) {
      return false
    }
    i = i + 1
  }
  true
}

///|
fn is_bracketed_ip_literal(text : StringView) -> Bool {
  let len = text.length()
  if len == 0 {
    return false
  }
  let first = text.unsafe_get(0).to_int()
  if first == 0x76 || first == 0x56 {
    return is_ipvfuture_literal(text)
  }
  let literal = match text.find("%") {
    Some(index) => {
      if !is_valid_ipv6_zone(text[index + 1:]) {
        return false
      }
      text[:index]
    }
    None => text
  }
  match literal.find("::") {
    Some(index) => {
      let left = literal[:index]
      let right = literal[index + 2:]
      if left.find("::") is Some(_) || right.find("::") is Some(_) {
        return false
      }
      let left_groups = count_ipv6_side_groups(left, false)
      let right_groups = count_ipv6_side_groups(right, true)
      left_groups >= 0 && right_groups >= 0 && left_groups + right_groups < 8
    }
    None => count_ipv6_side_groups(literal, true) == 8
  }
}

// Split a `host[:port]` authority into its host and port. Bracketed IP
// literals keep their brackets because `split_url` exposes the authority
// spelling; `None` means the authority is malformed. An unbracketed authority
// may contain at most one colon, and a bracketed IP literal needs exactly one
// closing bracket followed by the end of the authority or a port separator
// whose text contains no brackets or further colons. A valid host with an
// invalid explicit port keeps the host and reports `-1`, matching the
// best-effort contract of `split_url`.

///|
fn split_url_host_port(
  host_port : StringView,
  default_port : Int32,
) -> (String, Int32)? {
  if host_port.length() == 0 {
    return Some(("", default_port))
  }
  if has_invalid_authority_char(host_port) {
    return None
  }
  if host_port.has_prefix("[") {
    let close = match host_port.find("]") {
      Some(index) => index
      None => return None
    }
    let literal = host_port[:close + 1].to_owned()
    let address = strip_ipv6_brackets(literal)
    if !is_bracketed_ip_literal(address) {
      return None
    }
    let rest = host_port[close + 1:]
    if rest.length() == 0 {
      return Some((literal, default_port))
    }
    if !rest.has_prefix(":") {
      return None
    }
    let port_text = rest[1:]
    if port_text.find(":") is Some(_) ||
      port_text.find("[") is Some(_) ||
      port_text.find("]") is Some(_) {
      return None
    }
    Some(
      (
        literal,
        if port_text.length() == 0 {
          default_port
        } else {
          parse_port(port_text)
        },
      ),
    )
  } else {
    if host_port.find("[") is Some(_) || host_port.find("]") is Some(_) {
      return None
    }
    let colon = host_port.find(":")
    let reg_name = match colon {
      Some(index) => host_port[:index]
      None => host_port
    }
    if has_invalid_reg_name_percent(reg_name) {
      return None
    }
    match colon {
      None => Some((host_port.to_owned(), default_port))
      Some(colon) => {
        let host = host_port[:colon].to_owned()
        if host == "" {
          return None
        }
        let port_text = host_port[colon + 1:]
        if port_text.find(":") is Some(_) {
          return None
        }
        Some(
          (
            host,
            if port_text.length() == 0 {
              default_port
            } else {
              parse_port(port_text)
            },
          ),
        )
      }
    }
  }
}

// Split an absolute URL into (scheme, host, port). The scheme is "" when the
// URL has no valid scheme; the port falls back to the scheme default when it
// is not explicit and the scheme has a known default (http/https, or a
// schemeless URL resolved as HTTP); an explicit but unparsable port, an
// unknown scheme without a port, or an unknown scheme with an empty port
// yields -1. A malformed authority yields an empty host and -1 so callers do
// not record bogus `server.*` attributes.

///|
fn split_url_parts(url : String) -> (String, String, Int32) {
  let (scheme, scheme_end, has_authority) = parse_url_prefix(url)
  let after_scheme = match scheme_end {
    // A scheme followed by a bare colon has no authority.
    Some(index) => if has_authority { url[index:] } else { "" }
    // A network-path reference (`//authority/path`) has an authority even
    // though it has no scheme. Treat it like an absolute URL after its scheme
    // so that `split_url` reports the same host/port as `url.full` and
    // `url.path` handling.
    None =>
      if url.has_prefix("//") {
        url[2:]
      } else if has_invalid_scheme_separator(url) {
        // An invalid scheme separator is part of a relative path, so it does
        // not introduce an authority. Reporting its text as a host would leak
        // a path segment into `server.address`-style consumers.
        ""
      } else {
        url
      }
  }
  // Only HTTP has a known default port here. A schemeless reference is
  // resolved as HTTP, but another scheme (for example `ftp`) has no port we
  // can infer, so report -1 instead of fabricating port 80. An explicit port
  // on an unknown scheme is still parsed and recorded.
  let default_port = match scheme {
    "https" => 443
    "http" | "" => 80
    _ => -1
  }
  let authority_end = find_authority_end(after_scheme)
  let authority = after_scheme[:authority_end]
  if has_invalid_authority_char(authority) {
    return (scheme, "", -1)
  }
  let host_port = match authority.rev_find("@") {
    Some(index) => authority[index + 1:]
    None => authority
  }
  match split_url_host_port(host_port, default_port) {
    Some((host, port)) => (scheme, host, port)
    None => (scheme, "", -1)
  }
}

// Lower-case scheme of an absolute URL, without the `://` separator.
// Returns "" when the URL has no scheme or the text before `://` is not a
// valid scheme.

///|
pub fn split_scheme(url : String) -> String {
  split_url_parts(url).0
}

// Best-effort split of an absolute URL into (host, port). The port falls back
// to the scheme default for `http` (80), `https` (443) and schemeless
// references (80); an unknown scheme without an explicit port and an explicit
// but unparsable port yield -1, and the URL is still traced.

///|
pub fn split_url(url : String) -> (String, Int32) {
  let (_, host, port) = split_url_parts(url)
  (host, port)
}

// Strip the square brackets of a bracketed IPv6 literal so that
// `server.address` holds the bare address rather than the URI syntax.

///|
fn strip_ipv6_brackets(address : String) -> String {
  if address.has_prefix("[") && address.has_suffix("]") {
    address[1:address.length() - 1].to_owned()
  } else {
    address
  }
}

// Rewrite the `userinfo` (credentials) component of an absolute URL or a
// network-path reference (`//user:pass@host/path`). URLs without an authority
// or without userinfo are returned unchanged; `@` outside the authority (in a
// path, query or fragment) is preserved.

///|
fn rewrite_url_userinfo(url : String, replacement : String) -> String {
  let authority_start = if url.has_prefix("//") {
    Some(2)
  } else {
    // A `://` sequence only introduces an authority when it follows a valid
    // scheme. An authority-less absolute URI such as `http:/path` may contain
    // `://` later in its path, query or fragment; that text is not userinfo.
    let (_, scheme_end, has_authority) = parse_url_prefix(url)
    if has_authority {
      scheme_end
    } else {
      None
    }
  }
  let authority_start = match authority_start {
    Some(value) => value
    None => return url
  }
  let rest = url[authority_start:]
  let authority_end = find_authority_end(rest)
  let authority = rest[:authority_end]
  match authority.rev_find("@") {
    Some(at) => {
      let sb = StringBuilder(capacity=url.length() * 2)
      sb.write_stringview(url[:authority_start])
      sb.write_string(replacement)
      sb.write_stringview(authority[at + 1:])
      sb.write_stringview(rest[authority_end:])
      sb.to_string()
    }
    None => url
  }
}

// Remove `userinfo` entirely before the URL is handed to the transport, which
// cannot use it and would otherwise include the credentials in the host name.

///|
fn strip_url_userinfo(url : String) -> String {
  rewrite_url_userinfo(url, "")
}

// Replace `userinfo` with the HTTP semantic-conventions `REDACTED` marker.

///|
fn redact_url_userinfo(url : String) -> String {
  rewrite_url_userinfo(url, "REDACTED:REDACTED@")
}

// Redact known sensitive values in the query component, leaving the path and
// fragment untouched.

///|
fn redact_url_query(url : String) -> String {
  let fragment_start = match url.find("#") {
    Some(index) => index
    None => url.length()
  }
  let query_start = match url.find("?") {
    Some(index) => if index < fragment_start { index } else { return url }
    None => return url
  }
  let query_begin = query_start + 1
  let query = url[query_begin:fragment_start].to_owned()
  let redacted = @sdk.redact_sensitive_query_string(query)
  let sb = StringBuilder(capacity=url.length())
  sb.write_stringview(url[:query_begin])
  sb.write_string(redacted)
  sb.write_stringview(url[fragment_start:])
  sb.to_string()
}

// Sanitize an absolute URL or network-path reference for the `url.full`
// attribute: replace the `userinfo` (credentials) component with the semantic
// conventions `REDACTED` marker and redact known sensitive query parameter
// values. The fragment is preserved, as the HTTP semantic conventions require.

///|
pub fn redact_url(url : String) -> String {
  redact_url_query(redact_url_userinfo(url))
}

///|
fn map_capacity_for_entries(entries : Int32) -> Int32 {
  let capacity = entries.next_power_of_two()
  if entries > capacity * 13 / 16 {
    capacity * 2
  } else {
    capacity
  }
}

// Replace unpaired UTF-16 surrogates with U+FFFD so that request header
// strings can always be encoded as UTF-8. Well-formed strings are returned
// unchanged.

///|
fn sanitize_utf16_surrogates(value : String) -> String {
  let len = value.length()
  let mut i = 0
  while i < len {
    let unit = value.unsafe_get(i).to_int()
    if unit >= 0xD800 && unit <= 0xDBFF {
      if i + 1 < len {
        let next = value.unsafe_get(i + 1).to_int()
        if next >= 0xDC00 && next <= 0xDFFF {
          i = i + 2
          continue
        }
      }
      break
    } else if unit >= 0xDC00 && unit <= 0xDFFF {
      break
    }
    i = i + 1
  }
  if i >= len {
    return value
  }
  let sb = StringBuilder(capacity=len)
  let mut j = 0
  while j < len {
    let unit = value.unsafe_get(j).to_int()
    if unit >= 0xD800 && unit <= 0xDBFF {
      if j + 1 < len {
        let next = value.unsafe_get(j + 1).to_int()
        if next >= 0xDC00 && next <= 0xDFFF {
          sb.write_char(unit.unsafe_to_char())
          sb.write_char(next.unsafe_to_char())
          j = j + 2
          continue
        }
      }
      sb.write_char((0xFFFD).unsafe_to_char())
    } else if unit >= 0xDC00 && unit <= 0xDFFF {
      sb.write_char((0xFFFD).unsafe_to_char())
    } else {
      sb.write_char(unit.unsafe_to_char())
    }
    j = j + 1
  }
  sb.to_string()
}

///|
fn plain_headers(
  headers : Map[String, String]?,
  extra? : Int32,
) -> Map[@http.CaseInsensitiveString, String] {
  let extra = extra.unwrap_or(0)
  match headers {
    Some(values) => {
      let total = values.length() + extra
      let out = Map([], capacity=map_capacity_for_entries(total))
      for key, value in values {
        // Header strings are written as UTF-8 by the transport; replace
        // unpaired surrogates instead of aborting the request.
        out.set(
          @http.CaseInsensitiveString(sanitize_utf16_surrogates(key)),
          sanitize_utf16_surrogates(value),
        )
      }
      out
    }
    None => Map([], capacity=map_capacity_for_entries(extra + 1))
  }
}

// Trim HTTP optional whitespace (SP / HTAB only) from both ends of a header
// value. The semantic conventions define captured header values and
// `user_agent.original` without the surrounding OWS.

///|
fn trim_header_ows(value : StringView) -> StringView {
  let len = value.length()
  let mut start = 0
  while start < len {
    let code = value.unsafe_get(start).to_int()
    if code != 0x20 && code != 0x09 {
      break
    }
    start = start + 1
  }
  let mut end = len
  while end > start {
    let code = value.unsafe_get(end - 1).to_int()
    if code != 0x20 && code != 0x09 {
      break
    }
    end = end - 1
  }
  value.clamped_view(start~, end~)
}

// Whether a code unit is an HTTP token character (RFC 9110 `tchar`), matching
// the validation the async HTTP transport applies to request header names.

///|
fn is_http_token_code(code : Int32) -> Bool {
  (code >= 0x30 && code <= 0x39) ||
  (code >= 0x41 && code <= 0x5A) ||
  (code >= 0x61 && code <= 0x7A) ||
  code == 0x21 ||
  (code >= 0x23 && code <= 0x27) ||
  code == 0x2A ||
  code == 0x2B ||
  code == 0x2D ||
  code == 0x2E ||
  code == 0x5E ||
  code == 0x5F ||
  code == 0x60 ||
  code == 0x7C ||
  code == 0x7E
}

///|
fn is_valid_http_header_name(name : String) -> Bool {
  let len = name.length()
  if len == 0 {
    return false
  }
  let mut i = 0
  while i < len {
    if !is_http_token_code(name.unsafe_get(i).to_int()) {
      return false
    }
    i = i + 1
  }
  true
}

// Remove CR and LF from a header value. This mirrors the sanitization the
// async HTTP transport performs before writing a field, so a captured value is
// the value that actually went on the wire rather than the caller's raw input.

///|
fn sanitize_wire_header_value(value : String) -> String {
  let len = value.length()
  let mut i = 0
  while i < len {
    let code = value.unsafe_get(i).to_int()
    if code == 0x0D || code == 0x0A {
      break
    }
    i = i + 1
  }
  if i >= len {
    return value
  }
  let sb = StringBuilder(capacity=len)
  let mut j = 0
  while j < len {
    let code = value.unsafe_get(j).to_int()
    if code != 0x0D && code != 0x0A {
      sb.write_char(value.unsafe_get(j).unsafe_to_char())
    }
    j = j + 1
  }
  sb.to_string()
}

// Whether the transport can use this `Content-Length` value. HTTP defines the
// field value as one or more ASCII digits, so signs, digit separators and
// other prefixes are malformed even though the transport's integer parser
// accepts them. The count must also fit in a non-negative `Int64`.

///|
fn is_usable_content_length(value : String) -> Bool {
  let value = value.trim()
  let len = value.length()
  if len == 0 {
    return false
  }
  let mut i = 0
  while i < len {
    let code = value.unsafe_get(i).to_int()
    if code < 0x30 || code > 0x39 {
      return false
    }
    i = i + 1
  }
  try @string.parse_int64(value, radix=10) >= 0L catch {
    _ => false
  }
}

// Parse a response `Content-Length` value for `http.response.body.size`. The
// same digit-only grammar as request framing applies, and the value must fit
// in a non-negative `Int32`.

///|
fn declared_response_body_size(value : String) -> Int32? {
  if !is_usable_content_length(value) {
    return None
  }
  match
    (Some(@string.parse_int64(value.trim(), radix=10)) catch { _ => None }) {
    Some(size) if size >= 0L && size <= 2147483647L => Some(size.to_int())
    _ => None
  }
}

// Choose the `http.response.body.size` value. `Content-Length` describes the
// message body only when no `Transfer-Encoding` is present: RFC 9112 requires
// recipients to ignore it when a transfer coding is applied, so the size read
// by the transport is authoritative. The transport removes `Content-Length`
// when it transparently decompresses a response, so an encoded response
// without a trustworthy length keeps the size unknown when automatic
// decompression is enabled. When the caller supplied `Accept-Encoding`, the
// transport returns the encoded bytes unchanged and a close-delimited body
// size is still known even without a length header.

///|
fn response_body_size(
  headers : @http.Headers,
  body_size : Int32,
  auto_decompress : Bool,
) -> Int32? {
  let encoded = match
    headers.get(@http.CaseInsensitiveString("content-encoding")) {
    Some(value) => {
      let normalized = value.trim().to_owned()
      normalized != "" && @http.CaseInsensitiveString(normalized) != "identity"
    }
    None => false
  }
  if headers.get(@http.CaseInsensitiveString("transfer-encoding")) is Some(_) {
    if encoded && auto_decompress {
      return None
    }
    return Some(body_size)
  }
  let declared : Int32? = match
    headers.get(@http.CaseInsensitiveString("content-length")) {
    Some(value) => declared_response_body_size(value)
    None => None
  }
  if encoded && auto_decompress && declared is None {
    return None
  }
  Some(declared.unwrap_or(body_size))
}

// Choose the `http.response.body.size` recorded for a completed response. A
// HEAD response has no payload, but the HTTP semantic conventions define its
// body size as the `Content-Length` header, which describes the representation
// a GET would return. Other methods keep the known non-zero body size.

///|
fn response_body_size_for_request(
  request_method : @http.RequestMethod,
  headers : @http.Headers,
  body_size : Int32,
  auto_decompress : Bool,
) -> Int32? {
  let size = match request_method {
    Head =>
      match headers.get(@http.CaseInsensitiveString("content-length")) {
        Some(value) => declared_response_body_size(value)
        None => None
      }
    _ =>
      if body_size > 0 {
        response_body_size(headers, body_size, auto_decompress)
      } else {
        None
      }
  }
  match size {
    Some(size) if size > 0 => Some(size)
    _ => None
  }
}

// Reconstruct the request headers that the async HTTP transport writes. The
// transport filters invalid names, strips CR/LF from values, writes a usable
// `Content-Length`, drops `Transfer-Encoding` and adds `Accept-Encoding` and
// request-body framing itself, without updating the caller's map. Header
// capture must therefore describe this wire form, not the pre-send map.

///|
fn wire_request_headers(
  headers : @http.Headers,
  request_body_size : Int32,
) -> @http.Headers {
  let out : @http.Headers = Map(
    [],
    capacity=map_capacity_for_entries(headers.length() + 2),
  )
  let mut has_accept_encoding = false
  let mut has_content_length = false
  for key, value in headers {
    let name = key.to_string()
    if !is_valid_http_header_name(name) {
      continue
    }
    let lower = name.to_lower()
    if lower == "content-length" {
      // A usable caller-supplied length selects fixed-length framing and is
      // forwarded per request. Usability is decided before CR/LF
      // sanitization, matching `request_framing_headers`: a value such as
      // `5\r\n6` is rejected by the transport even though stripping the CR/LF
      // would leave digits.
      if is_usable_content_length(value) {
        has_content_length = true
        out.set(key, sanitize_wire_header_value(value))
      }
      continue
    }
    if lower == "transfer-encoding" {
      continue
    }
    if lower == "accept-encoding" {
      has_accept_encoding = true
    }
    out.set(key, sanitize_wire_header_value(value))
  }
  if !has_accept_encoding {
    out.set(@http.CaseInsensitiveString("accept-encoding"), "gzip,identity")
  }
  // A non-empty request body is sent with chunked framing unless the caller
  // supplied a `Content-Length`. An empty request body has no body-framing
  // field at all: the transport ends the header block with a bare CRLF rather
  // than adding `Content-Length: 0` (unlike a response with no body). Capture
  // exactly that wire form.
  if request_body_size > 0 && !has_content_length {
    out.set(@http.CaseInsensitiveString("transfer-encoding"), "chunked")
  }
  out
}

///|
fn traced_headers(
  headers : Map[String, String]?,
  span_context : @api.SpanContext,
  context : @context.Context,
) -> Map[@http.CaseInsensitiveString, String] {
  let out = plain_headers(headers, extra=3)
  // Inject through the process-wide propagator so that the headers written are
  // the ones selected by `OTEL_PROPAGATORS` (by default `traceparent`,
  // `tracestate` and `baggage`). The carrier reads and writes `out` directly.
  let carrier = @propagation.TextMapCarrier::from_getter_setter(
    fn(key) { out.get(@http.CaseInsensitiveString(key)) },
    fn(key, value) { out.set(@http.CaseInsensitiveString(key), value) },
    remove=fn(key) { out.remove(@http.CaseInsensitiveString(key)) },
  )
  @propagation.global_propagator().inject(
    context.with_span(span_context),
    carrier,
  )
  out
}

// Whether the authority has an explicit but empty port, which RFC 3986
// defines as the scheme's default port. The HTTP transport treats a trailing
// colon as part of the hostname, so remove it before handing the URL over.

///|
fn authority_has_empty_port(authority : StringView) -> Bool {
  let host_port = match authority.rev_find("@") {
    Some(index) => authority[index + 1:]
    None => authority
  }
  if host_port.has_prefix("[") {
    match host_port.find("]") {
      Some(close) => {
        let rest = host_port[close + 1:]
        rest.length() == 1 && rest.unsafe_get(0).unsafe_to_char() == ':'
      }
      None => false
    }
  } else {
    match host_port.find(":") {
      Some(colon) => colon + 1 == host_port.length()
      None => false
    }
  }
}

///|
fn scheme_has_uppercase(url : String, scheme_end : Int32) -> Bool {
  let len = scheme_end - 3
  let mut i = 0
  while i < len {
    let code = url.unsafe_get(i).to_int()
    if code >= 65 && code <= 90 {
      return true
    }
    i = i + 1
  }
  false
}

// The async HTTP client only accepts lower-case `http` and `https` schemes
// and does not understand an empty port. Normalize those two RFC 3986 forms
// before either the traced or the untraced request path reaches the
// transport. Other schemes are left untouched so their existing transport
// errors do not change.

///|
fn normalize_url_for_transport(url : String) -> String {
  let (scheme, scheme_end) = parse_url_scheme(url)
  let scheme_end = match scheme_end {
    Some(value) => value
    None => return url
  }
  if scheme != "http" && scheme != "https" {
    return url
  }
  let after_scheme = url[scheme_end:]
  let authority_end = find_authority_end(after_scheme)
  let authority = after_scheme[:authority_end]
  let empty_port = authority_has_empty_port(authority)
  if !empty_port && !scheme_has_uppercase(url, scheme_end) {
    return url
  }
  let sb = StringBuilder(capacity=url.length())
  sb.write_string(scheme)
  sb.write_string("://")
  if empty_port {
    sb.write_stringview(authority[:authority.length() - 1])
  } else {
    sb.write_stringview(authority)
  }
  sb.write_stringview(after_scheme[authority_end:])
  sb.to_string()
}

// Split an absolute URL into the origin (`scheme://authority`) and the
// request target (path and query). The fragment is not sent on the wire.
// Values that do not have a valid `scheme://` prefix are passed to the HTTP
// client unchanged so that it reports the same URL error as `@http.request`.

///|
fn split_url_for_transport(url : String) -> (String, String) {
  // `moonbitlang/async/http` treats the authority as a host name and cannot
  // use URI userinfo, so a URL like `http://user:pass@host/` would fail DNS
  // resolution. Remove the userinfo before handing the URL to the transport;
  // the original URL is still used for span attributes, where `redact_url`
  // redacts the credentials.
  let url = strip_url_userinfo(normalize_url_for_transport(url))
  match parse_url_scheme(url).1 {
    Some(scheme_end) => {
      let after_scheme = url[scheme_end:]
      let authority_end = find_authority_end(after_scheme)
      let origin = url[:scheme_end + authority_end].to_owned()
      let rest = after_scheme[authority_end:]
      let without_fragment = match rest.find("#") {
        Some(index) => rest[:index]
        None => rest
      }
      let target = if without_fragment.length() == 0 {
        "/"
      } else if without_fragment.unsafe_get(0).unsafe_to_char() == '?' {
        // An absolute URL without a path is sent to the root path, with the
        // query preserved.
        "/" + without_fragment.to_owned()
      } else {
        without_fragment.to_owned()
      }
      (origin, target)
    }
    None => (url, "/")
  }
}

// Authority-form request target of a CONNECT request, as required by RFC 9110
// (`CONNECT host:port HTTP/1.1`). Returns `None` when the URL has no usable
// scheme and authority; the caller then keeps the ordinary path-form target
// so an invalid URL still reaches the HTTP client's normal error handling.

///|
fn connect_authority_target(url : String) -> String? {
  let (scheme, host, port) = split_url_parts(url)
  if scheme == "" || host == "" || port < 0 {
    return None
  }
  Some(host + ":" + port.to_string())
}

// The async client accepts a per-request `Content-Length`, but drops it from
// the persistent headers used to construct the client. Forward a usable value
// as request framing so callers can select fixed-length bodies; an unusable
// value is ignored and the transport falls back to chunked framing.

///|
fn request_framing_headers(headers : @http.Headers) -> @http.Headers {
  match headers.get(@http.CaseInsensitiveString("content-length")) {
    Some(value) =>
      if is_usable_content_length(value) {
        Map([(@http.CaseInsensitiveString("content-length"), value)])
      } else {
        Map([], capacity=1)
      }
    None => Map([], capacity=1)
  }
}

// Send one request through the streaming HTTP client and return the response
// together with the client that still owns the unread body. On failure the
// client is closed before the error propagates; on success the caller owns it.

///|
async fn open_request(
  url : String,
  request_method : @http.RequestMethod,
  headers : @http.Headers,
  body : &@io.Data,
) -> (@http.Response, @http.Client) {
  let (origin, path_target) = split_url_for_transport(url)
  let target = match request_method {
    Connect =>
      match connect_authority_target(url) {
        Some(authority) => authority
        None => path_target
      }
    _ => path_target
  }
  let framing_headers = request_framing_headers(headers)
  let client = @http.Client(origin, headers~)
  errdefer client.close()
  client.request(request_method, target, extra_headers=framing_headers)
  client.write(body)
  let response = client.end_request()
  (response, client)
}

// The attributes known before the client span starts. Passing them at span
// creation makes them available to samplers, as the HTTP semantic conventions
// require for `http.request.method`, `url.full` and `server.address`/`port`.

///|
fn initial_client_attributes(
  url : String,
  request_method : @http.RequestMethod,
  request_size : Int32,
) -> Map[String, @sdk.AttributeValue] {
  let attributes : Map[String, @sdk.AttributeValue] = Map([], capacity=11)
  attributes.set(
    @sdk.HTTP_REQUEST_METHOD,
    method_attribute_value(request_method),
  )
  if request_size > 0 {
    attributes.set(
      @sdk.HTTP_REQUEST_BODY_SIZE,
      @sdk.IntValue(request_size.to_int64()),
    )
  }
  // `url.full` must not leak credentials: redact the userinfo component.
  attributes.set(@sdk.URL_FULL, @sdk.StringValue(redact_url(url)))
  attributes.set(@sdk.NETWORK_TRANSPORT, transport_tcp)
  attributes.set(@sdk.NETWORK_PROTOCOL_NAME, protocol_name_http)
  // `moonbitlang/async/http` speaks HTTP/1.1 only.
  attributes.set(@sdk.NETWORK_PROTOCOL_VERSION, protocol_version_http_1_1)
  let (scheme, host, port) = split_url_parts(url)
  if scheme != "" {
    attributes.set(@sdk.URL_SCHEME, @sdk.StringValue(scheme))
    let host = strip_ipv6_brackets(host)
    // A relative reference has no authority, so it has no known server
    // address or port. Do not turn its first path segment into fabricated
    // `server.*` attributes.
    if host != "" {
      attributes.set(@sdk.SERVER_ADDRESS, @sdk.StringValue(host))
      // `-1` marks an invalid explicit port; port 0 is a valid explicit value
      // and must still be recorded.
      if port >= 0 {
        attributes.set(@sdk.SERVER_PORT, @sdk.IntValue(port.to_int64()))
      }
    }
  }
  let (url_path, url_query) = split_url_path_query(url)
  attributes.set(
    @sdk.URL_PATH,
    @sdk.StringValue(if url_path == "" { "/" } else { url_path }),
  )
  let url_query = @sdk.redact_sensitive_query_string(url_query)
  if url_query != "" {
    attributes.set(@sdk.URL_QUERY, @sdk.StringValue(url_query))
  }
  match url_fragment(url) {
    Some(fragment) =>
      attributes.set(@sdk.URL_FRAGMENT, @sdk.StringValue(fragment))
    None => ()
  }
  attributes
}

// Record a request failure on `span` with the same triple the SDK's scoped
// spans use: an `error.type` attribute, an `Error` status and an `exception`
// event. The status description is the exception message, as recommended by
// the recording-errors convention, rather than a duplicate of `error.type`.

///|
fn record_request_exception(span : @sdk.SpanSdk, error : Error) -> Unit {
  let message = @debug.to_string(error)
  span.set_status(@api.StatusCode::Error, description=message)
  span.record_exception(error, escaped=true)
}

///|
fn record_request_error(span : @sdk.SpanSdk, error : Error) -> Unit {
  let type_name = error.to_string()
  span.set_attribute(@sdk.ERROR_TYPE, @sdk.StringValue(type_name))
  record_request_exception(span, error)
}

///|
fn record_wire_request(
  span : @sdk.SpanSdk,
  capture : @http_header_capture.HeaderCapture,
  headers : @http.Headers,
) -> Unit {
  match headers.get(@http.CaseInsensitiveString("user-agent")) {
    Some(value) =>
      span.set_attribute(
        @sdk.USER_AGENT_ORIGINAL,
        @sdk.StringValue(trim_header_ows(value[:]).to_owned()),
      )
    None => ()
  }
  capture.record_request(headers, span)
}

// Perform a traced HTTP request. The response headers, the fully read
// response body and the client span are returned; the span is ended before
// this function returns.
//
// The parent span and baggage are taken from `context` when given, and from
// the current context otherwise.

///|
pub async fn request(
  url : String,
  request_method : @http.RequestMethod,
  body : &@io.Data,
  headers? : Map[String, String],
  tracer? : @sdk.Tracer,
  span_name? : String,
  context? : @context.Context,
) -> (@http.Response, &@io.Data) {
  let active_tracer : @sdk.Tracer? = match tracer {
    Some(value) => Some(value)
    None => default_tracer()
  }
  match active_tracer {
    None => {
      let (response, client) = open_request(
        url,
        request_method,
        plain_headers(headers),
        body,
      )
      defer client.close()
      (response, client.read_all())
    }
    Some(tracer) => {
      let request_context : @context.Context = match context {
        Some(value) => value
        None => @context.current_context()
      }
      let method_name = http_method_name(request_method)
      // The request body is in memory, so its size is always known. It is
      // encoded once and the resulting bytes are passed to the transport. The
      // request attributes are created before the span so samplers can see
      // the HTTP method, URL and server attributes.
      let request_body : Bytes = body.binary()
      let request_size = request_body.length()
      let span = tracer.start_span(
        span_name.unwrap_or(method_name),
        kind=@api.SpanKind::Client,
        parent?=request_context.span_context(),
        attributes=initial_client_attributes(url, request_method, request_size),
      )
      defer span.end()
      let sent_headers = traced_headers(
        headers,
        span.context(),
        request_context,
      )
      // The transport requests gzip and decompresses the response only when
      // the caller did not provide its own `Accept-Encoding`.
      let auto_decompress = !sent_headers.contains(
        @http.CaseInsensitiveString("accept-encoding"),
      )
      let outcome = Ok(
        open_request(url, request_method, sent_headers, request_body),
      ) catch {
        error => Err(error)
      }
      // Capture after the request attempt: the HTTP client adds headers that
      // are not in the caller's map (`Host` and `User-Agent`) and its transport
      // filters/sanitizes the map while adding framing headers. Record the
      // wire form so the wildcard capture and `user_agent.original` describe
      // what was actually sent, including on a failed request.
      let wire_headers = wire_request_headers(sent_headers, request_size)
      let request_capture = @http_header_capture.HeaderCapture::from_env(
        @http_header_capture.ENV_CLIENT_REQUEST_HEADERS,
      )
      let (response, client) = match outcome {
        Ok(result) => result
        Err(error) => {
          record_request_error(span, error)
          record_wire_request(span, request_capture, wire_headers)
          raise error
        }
      }
      defer client.close()
      // Record the required status, error and response body size attributes
      // before optional header capture, so captured headers cannot consume the
      // attribute budget reserved for the semantic conventions. A failure
      // while reading the body (for example a truncated Content-Length) must
      // not erase the status that was actually received.
      span.set_attribute(
        @sdk.HTTP_RESPONSE_STATUS_CODE,
        @sdk.IntValue(response.code.to_int64()),
      )
      if response.code >= 400 {
        let status_text = response.code.to_string()
        span.set_attribute(@sdk.ERROR_TYPE, @sdk.StringValue(status_text))
        span.set_status(@api.StatusCode::Error)
      }
      let body_outcome = Ok(client.read_all()) catch { error => Err(error) }
      match body_outcome {
        Ok(response_body) => {
          let decoded_size = response_body.binary().length()
          match
            response_body_size_for_request(
              request_method,
              response.headers,
              decoded_size,
              auto_decompress,
            ) {
            Some(size) =>
              span.set_attribute(
                @sdk.HTTP_RESPONSE_BODY_SIZE,
                @sdk.IntValue(size.to_int64()),
              )
            None => ()
          }
        }
        Err(error) =>
          if response.code >= 400 {
            record_request_exception(span, error)
          } else {
            record_request_error(span, error)
          }
      }
      record_wire_request(span, request_capture, wire_headers)
      @http_header_capture.HeaderCapture::from_env(
        @http_header_capture.ENV_CLIENT_RESPONSE_HEADERS,
      ).record_response_with_cookies(response.headers, response.cookies, span)
      match body_outcome {
        Ok(response_body) => (response, response_body)
        Err(error) => raise error
      }
    }
  }
}

// Traced `GET` request (no request body).

///|
pub async fn get(
  url : String,
  headers? : Map[String, String],
  tracer? : @sdk.Tracer,
  span_name? : String,
  context? : @context.Context,
) -> (@http.Response, &@io.Data) {
  request(
    url,
    @http.RequestMethod::Get,
    b"",
    headers?,
    tracer?,
    span_name?,
    context?,
  )
}

// Traced `POST` request.

///|
pub async fn post(
  url : String,
  body : &@io.Data,
  headers? : Map[String, String],
  tracer? : @sdk.Tracer,
  span_name? : String,
  context? : @context.Context,
) -> (@http.Response, &@io.Data) {
  request(
    url,
    @http.RequestMethod::Post,
    body,
    headers?,
    tracer?,
    span_name?,
    context?,
  )
}

// Traced `PUT` request.

///|
pub async fn put(
  url : String,
  body : &@io.Data,
  headers? : Map[String, String],
  tracer? : @sdk.Tracer,
  span_name? : String,
  context? : @context.Context,
) -> (@http.Response, &@io.Data) {
  request(
    url,
    @http.RequestMethod::Put,
    body,
    headers?,
    tracer?,
    span_name?,
    context?,
  )
}

// Traced `DELETE` request.

///|
pub async fn delete(
  url : String,
  headers? : Map[String, String],
  tracer? : @sdk.Tracer,
  span_name? : String,
  context? : @context.Context,
) -> (@http.Response, &@io.Data) {
  request(
    url,
    @http.RequestMethod::Delete,
    b"",
    headers?,
    tracer?,
    span_name?,
    context?,
  )
}

// Traced `HEAD` request (no request body).

///|
pub async fn head(
  url : String,
  headers? : Map[String, String],
  tracer? : @sdk.Tracer,
  span_name? : String,
  context? : @context.Context,
) -> (@http.Response, &@io.Data) {
  request(
    url,
    @http.RequestMethod::Head,
    b"",
    headers?,
    tracer?,
    span_name?,
    context?,
  )
}

// Traced `PATCH` request.

///|
pub async fn patch(
  url : String,
  body : &@io.Data,
  headers? : Map[String, String],
  tracer? : @sdk.Tracer,
  span_name? : String,
  context? : @context.Context,
) -> (@http.Response, &@io.Data) {
  request(
    url,
    @http.RequestMethod::Patch,
    body,
    headers?,
    tracer?,
    span_name?,
    context?,
  )
}

// Traced `OPTIONS` request (no request body).

///|
pub async fn options(
  url : String,
  headers? : Map[String, String],
  tracer? : @sdk.Tracer,
  span_name? : String,
  context? : @context.Context,
) -> (@http.Response, &@io.Data) {
  request(
    url,
    @http.RequestMethod::Options,
    b"",
    headers?,
    tracer?,
    span_name?,
    context?,
  )
}

// Traced `TRACE` request (no request body).

///|
pub async fn trace(
  url : String,
  headers? : Map[String, String],
  tracer? : @sdk.Tracer,
  span_name? : String,
  context? : @context.Context,
) -> (@http.Response, &@io.Data) {
  request(
    url,
    @http.RequestMethod::Trace,
    b"",
    headers?,
    tracer?,
    span_name?,
    context?,
  )
}

// Traced `CONNECT` request (no request body).

///|
pub async fn connect(
  url : String,
  headers? : Map[String, String],
  tracer? : @sdk.Tracer,
  span_name? : String,
  context? : @context.Context,
) -> (@http.Response, &@io.Data) {
  request(
    url,
    @http.RequestMethod::Connect,
    b"",
    headers?,
    tracer?,
    span_name?,
    context?,
  )
}
