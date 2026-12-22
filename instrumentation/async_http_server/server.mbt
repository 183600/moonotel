// Tracing instrumentation for `moonbitlang/async/http` servers.
//
// `run_server` wraps `@http.Server::run_forever`: every request starts a
// SERVER span whose parent is extracted through the process-wide propagator
// (the W3C `traceparent` header by default), the extracted context is
// installed as the current context while the handler runs, and the span is
// ended when the handler returns (or raises).
//
// Use `ServerCall::respond` to send the response and record the status code on
// the span, and `ServerCall::start_span` to create child spans that are
// explicitly parented to the request even when several connections run
// concurrently.

///|
const INSTRUMENTATION_SCOPE : String = "183600/moonotel/instrumentation/async_http_server"

///|
fn map_capacity_for_entries(entries : Int32) -> Int32 {
  let capacity = entries.next_power_of_two()
  if entries > capacity * 13 / 16 {
    capacity * 2
  } else {
    capacity
  }
}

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

// The lazily derived tracer is cached per global provider so that a request
// does not allocate a new `Tracer`; replacing or removing the global provider
// invalidates the cache.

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

///|
fn http_method_name(request_method : @http.RequestMethod) -> String {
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
fn status_reason(status_code : Int32) -> String {
  match status_code {
    100 => "Continue"
    101 => "Switching Protocols"
    102 => "Processing"
    103 => "Early Hints"
    200 => "OK"
    201 => "Created"
    202 => "Accepted"
    203 => "Non-Authoritative Information"
    204 => "No Content"
    205 => "Reset Content"
    206 => "Partial Content"
    207 => "Multi-Status"
    208 => "Already Reported"
    226 => "IM Used"
    300 => "Multiple Choices"
    301 => "Moved Permanently"
    302 => "Found"
    303 => "See Other"
    304 => "Not Modified"
    305 => "Use Proxy"
    307 => "Temporary Redirect"
    308 => "Permanent Redirect"
    400 => "Bad Request"
    401 => "Unauthorized"
    402 => "Payment Required"
    403 => "Forbidden"
    404 => "Not Found"
    405 => "Method Not Allowed"
    406 => "Not Acceptable"
    407 => "Proxy Authentication Required"
    408 => "Request Timeout"
    409 => "Conflict"
    410 => "Gone"
    411 => "Length Required"
    412 => "Precondition Failed"
    413 => "Payload Too Large"
    414 => "URI Too Long"
    415 => "Unsupported Media Type"
    416 => "Range Not Satisfiable"
    417 => "Expectation Failed"
    418 => "I'm a Teapot"
    421 => "Misdirected Request"
    422 => "Unprocessable Entity"
    423 => "Locked"
    424 => "Failed Dependency"
    425 => "Too Early"
    426 => "Upgrade Required"
    428 => "Precondition Required"
    429 => "Too Many Requests"
    431 => "Request Header Fields Too Large"
    451 => "Unavailable For Legal Reasons"
    500 => "Internal Server Error"
    501 => "Not Implemented"
    502 => "Bad Gateway"
    503 => "Service Unavailable"
    504 => "Gateway Timeout"
    505 => "HTTP Version Not Supported"
    506 => "Variant Also Negotiates"
    507 => "Insufficient Storage"
    508 => "Loop Detected"
    510 => "Not Extended"
    511 => "Network Authentication Required"
    _ => ""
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

// Trim HTTP optional whitespace (SP / HTAB only) from both ends of a header
// value. The HTTP reader used by the instrumentation strips at most one leading
// space and keeps trailing whitespace, so numeric and authority values must be
// trimmed here before parsing.

///|
fn trim_header_ows(value : StringView) -> StringView {
  let len = value.length()
  let mut start = 0
  while start < len && is_http_ows(value.unsafe_get(start).unsafe_to_char()) {
    start = start + 1
  }
  let mut end = len
  while end > start && is_http_ows(value.unsafe_get(end - 1).unsafe_to_char()) {
    end = end - 1
  }
  if start == 0 && end == len {
    value
  } else {
    value.clamped_view(start~, end~)
  }
}

// Parse a non-negative decimal `Content-Length` value the same way the async
// HTTP transport does. Values that do not fit in an `Int64` are rejected so a
// hostile header cannot overflow the attribute.

///|
fn parse_content_length(text : StringView) -> Int64? {
  let value = @string.parse_uint64(text, radix=10) catch { _ => return None }
  let max = 9223372036854775807UL
  if value > max {
    return None
  }
  Some(value.reinterpret_as_int64())
}

// Declared request body size, from `Content-Length`. A `Transfer-Encoding`
// header means the body length is not given by `Content-Length` (RFC 9112),
// so the attribute is omitted in that case.

///|
fn request_body_size(
  headers : Map[@http.CaseInsensitiveString, String],
) -> Int64? {
  match headers.get(@http.CaseInsensitiveString("transfer-encoding")) {
    // Any Transfer-Encoding header, even an empty one, means Content-Length
    // no longer describes the body (RFC 9112 section 6.3).
    Some(_) => return None
    None => ()
  }
  match headers.get(@http.CaseInsensitiveString("content-length")) {
    Some(value) => parse_content_length(trim_header_ows(value[:]))
    None => None
  }
}

// Whether a code unit may start a URI scheme (`ALPHA`).

///|
fn is_scheme_start(code : Int32) -> Bool {
  (code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A)
}

// Whether a code unit may continue a URI scheme
// (`ALPHA / DIGIT / "+" / "-" / "."`).

///|
fn is_scheme_char(code : Int32) -> Bool {
  is_scheme_start(code) ||
  (code >= 0x30 && code <= 0x39) ||
  code == 0x2B ||
  code == 0x2D ||
  code == 0x2E
}

// Index of the `:` that terminates a valid URI scheme at the start of `path`,
// or `None` when the target does not start with a valid scheme.

///|
fn absolute_target_scheme_colon(path : String) -> Int32? {
  let len = path.length()
  if len == 0 || !is_scheme_start(path.unsafe_get(0).to_int()) {
    return None
  }
  let mut i = 1
  while i < len {
    let code = path.unsafe_get(i).to_int()
    if code == 0x3A {
      return Some(i)
    }
    if !is_scheme_char(code) {
      return None
    }
    i = i + 1
  }
  None
}

// End of a valid absolute-URI scheme at the start of `path`, just past its
// `://` separator. An absolute request target may use any registered scheme,
// not only `http`/`https`; treating an unknown scheme as an ordinary path
// would leave its userinfo in `url.path` and ignore its authority.

///|
fn absolute_target_scheme_end(path : String) -> Int32? {
  match absolute_target_scheme_colon(path) {
    Some(colon) =>
      if colon + 2 < path.length() &&
        path.unsafe_get(colon + 1).to_int() == 0x2F &&
        path.unsafe_get(colon + 2).to_int() == 0x2F {
        Some(colon + 3)
      } else {
        None
      }
    None => None
  }
}

// End of a valid absolute-URI scheme followed by a single `:` with no
// authority separator. The colon must be followed by `/`, `?`, `#` or the end
// of the target, so a schemeless `host:port` spelling (including an
// unparsable port) keeps its existing origin-form meaning.

///|
fn absolute_target_scheme_colon_end(path : String) -> Int32? {
  match absolute_target_scheme_colon(path) {
    Some(colon) => {
      let after = colon + 1
      if after < path.length() {
        let next = path.unsafe_get(after).to_int()
        if next != 0x2F && next != 0x3F && next != 0x23 {
          return None
        }
        if next == 0x2F &&
          after + 1 < path.length() &&
          path.unsafe_get(after + 1).to_int() == 0x2F {
          return None
        }
      }
      Some(after)
    }
    None => None
  }
}

///|
fn split_path_query(path : String) -> (String, String) {
  let rest : StringView = match absolute_target_scheme_end(path) {
    Some(index) => {
      let after_scheme = path[index:]
      let mut authority_end = 0
      while authority_end < after_scheme.length() &&
            after_scheme.unsafe_get(authority_end).to_int() != 0x2F &&
            after_scheme.unsafe_get(authority_end).to_int() != 0x3F &&
            after_scheme.unsafe_get(authority_end).to_int() != 0x23 {
        authority_end = authority_end + 1
      }
      after_scheme[authority_end:]
    }
    None =>
      match absolute_target_scheme_colon_end(path) {
        Some(index) => path[index:]
        None => path[:]
      }
  }
  // A fragment is not part of the request target components: drop it before
  // looking for the query separator.
  let without_fragment = match rest.find("#") {
    Some(index) => rest[:index]
    None => rest
  }
  match without_fragment.find("?") {
    Some(index) => {
      let path_part = without_fragment[:index]
      (
        if path_part.length() == 0 {
          "/"
        } else {
          path_part.to_owned()
        },
        without_fragment[index + 1:].to_owned(),
      )
    }
    None =>
      if without_fragment.length() == 0 {
        ("/", "")
      } else {
        (without_fragment.to_owned(), "")
      }
  }
}

// End of the `http://` or `https://` prefix of an absolute HTTP request
// target. Unlike `absolute_target_scheme_end`, this is restricted to the
// schemes whose default ports and server-attribute semantics are known.

///|
fn http_absolute_target_scheme_end(path : String) -> Int32? {
  let lower = path.to_lower()
  if lower.has_prefix("http://") {
    Some(7)
  } else if lower.has_prefix("https://") {
    Some(8)
  } else {
    None
  }
}

// The scheme of the request target. An absolute-form target may carry any URI
// scheme; origin-form and other targets use the server's HTTP default.

///|
fn request_target_scheme(path : String) -> String {
  match absolute_target_scheme_end(path) {
    Some(end) => path[:end - 3].to_lower().to_owned()
    None =>
      match absolute_target_scheme_colon_end(path) {
        Some(end) => path[:end - 1].to_lower().to_owned()
        None => "http"
      }
  }
}

// Parse the incoming trace context of a request through the process-wide
// propagator (see `@propagation.global_propagator`), which by default handles
// the W3C `traceparent`/`tracestate` headers and `baggage`. Request headers
// are already keyed case-insensitively. The second result reports whether the
// extracted context carries baggage.

///|
fn extract_context_with_baggage(
  headers : Map[@http.CaseInsensitiveString, String],
) -> (@context.Context, Bool) {
  let carrier = @propagation.TextMapCarrier::from_getter(fn(key) {
    headers.get(@http.CaseInsensitiveString(key))
  })
  let context = @propagation.global_propagator().extract(carrier)
  (context, context.has_baggage())
}

///|
pub fn extract_context(
  headers : Map[@http.CaseInsensitiveString, String],
) -> @context.Context {
  extract_context_with_baggage(headers).0
}

// Parse the parent SpanContext of an incoming request through the
// process-wide propagator, if the request carries one.

///|
pub fn extract_parent(
  headers : Map[@http.CaseInsensitiveString, String],
) -> @api.SpanContext? {
  extract_context(headers).span_context()
}

// Strip the square brackets of a bracketed IPv6 literal so that
// `server.address` holds the bare address, matching `client_host_string`.

///|
fn strip_ipv6_brackets(address : String) -> String {
  if address.has_prefix("[") && address.has_suffix("]") {
    address[1:address.length() - 1].to_owned()
  } else {
    address
  }
}

// The host[:port] component of an absolute-form request target
// (`http://[userinfo@]host[:port]/path`), or `None` when the target is not in
// absolute-form or carries no host. Any userinfo prefix is discarded because
// it is not part of `server.address`.

///|
fn absolute_target_authority(path : String) -> String? {
  let rest : StringView = match http_absolute_target_scheme_end(path) {
    Some(index) => path[index:]
    None => return None
  }
  let mut end = 0
  while end < rest.length() {
    let code = rest.unsafe_get(end).to_int()
    if code == 0x2F || code == 0x3F || code == 0x23 {
      break
    }
    end = end + 1
  }
  let authority = rest[:end]
  let host = match authority.rev_find("@") {
    Some(index) => authority[index + 1:]
    None => authority
  }
  if host.length() == 0 {
    None
  } else {
    Some(host.to_owned())
  }
}

///|
fn is_absolute_target(path : String) -> Bool {
  if http_absolute_target_scheme_end(path) is Some(_) {
    true
  } else {
    match absolute_target_scheme_colon_end(path) {
      Some(end) => {
        let scheme = path[:end - 1].to_lower()
        scheme == "http" || scheme == "https"
      }
      None => false
    }
  }
}

///|
fn is_forbidden_authority_char(code : Int32) -> Bool {
  code == 0x22 ||
  code == 0x3C ||
  code == 0x3E ||
  code == 0x40 ||
  code == 0x5C ||
  code == 0x5E ||
  code == 0x60 ||
  code == 0x7B ||
  code == 0x7C ||
  code == 0x7D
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

// Split a `host[:port]` authority into its bare address and port. `None`
// means the authority is malformed and must not contribute `server.*`
// attributes: URI path/query/fragment delimiters cannot appear in an
// authority, a bracketed IP literal needs exactly one closing bracket
// followed by the end of the authority or a port separator, and an
// unbracketed authority may contain at most one colon. A syntactically valid
// host with an invalid explicit port keeps its address and reports `-1`, so
// the caller can still record `server.address` without a port.

///|
fn split_host_authority(
  authority : String,
  default_port : Int32,
) -> (String, Int32)? {
  if authority == "" ||
    authority.find("/") is Some(_) ||
    authority.find("?") is Some(_) ||
    authority.find("#") is Some(_) {
    return None
  }
  let authority_len = authority.length()
  let mut i = 0
  while i < authority_len {
    let code = authority.unsafe_get(i).to_int()
    if code <= 0x20 || code >= 0x7F || is_forbidden_authority_char(code) {
      return None
    }
    i = i + 1
  }
  if authority.has_prefix("[") {
    let close = match authority.find("]") {
      Some(index) => index
      None => return None
    }
    let address = strip_ipv6_brackets(authority[:close + 1].to_owned())
    if !is_bracketed_ip_literal(address) {
      return None
    }
    let rest = authority[close + 1:]
    if rest == "" {
      return Some((address, default_port))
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
        address,
        if port_text.length() == 0 {
          default_port
        } else {
          parse_port(port_text)
        },
      ),
    )
  } else {
    if authority.find("[") is Some(_) || authority.find("]") is Some(_) {
      return None
    }
    let colon = authority.find(":")
    let reg_name = match colon {
      Some(index) => authority[:index]
      None => authority[:]
    }
    if has_invalid_reg_name_percent(reg_name) {
      return None
    }
    match colon {
      None => Some((authority, default_port))
      Some(colon) => {
        let address = authority[:colon].to_owned()
        if address == "" {
          return None
        }
        let port_text = authority[colon + 1:]
        if port_text.find(":") is Some(_) {
          return None
        }
        Some(
          (
            address,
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

// Find `delimiter` outside a quoted string. Backslash escapes inside quotes
// are skipped so a comma or semicolon in a quoted parameter value does not
// split the header.

///|
fn find_delimiter_outside_quotes(
  value : StringView,
  delimiter : Int32,
) -> Int32? {
  let len = value.length()
  let mut i = 0
  let mut in_quotes = false
  while i < len {
    let code = value.unsafe_get(i).to_int()
    if in_quotes {
      if code == 0x5C {
        // Backslash escape: skip the escaped code unit.
        i = i + 2
        continue
      }
      if code == 0x22 {
        in_quotes = false
      }
    } else if code == 0x22 {
      in_quotes = true
    } else if code == delimiter {
      return Some(i)
    }
    i = i + 1
  }
  None
}

// Trim OWS and remove the surrounding quotes of a `Forwarded` parameter value.
// Backslash escapes inside a quoted string are resolved. An unterminated or
// otherwise malformed quoted string yields `None`.

///|
fn unquote_forwarded_value(value : StringView) -> String? {
  let value = trim_header_ows(value)
  let len = value.length()
  if len >= 2 &&
    value.unsafe_get(0).to_int() == 0x22 &&
    value.unsafe_get(len - 1).to_int() == 0x22 {
    let sb = StringBuilder(capacity=len)
    let mut i = 1
    let end = len - 1
    while i < end {
      let code = value.unsafe_get(i).to_int()
      if code == 0x5C {
        i = i + 1
        if i >= end {
          return None
        }
        sb.write_char(value.unsafe_get(i).unsafe_to_char())
      } else if code == 0x22 {
        return None
      } else {
        sb.write_char(value.unsafe_get(i).unsafe_to_char())
      }
      i = i + 1
    }
    Some(sb.to_string())
  } else if value.find("\"") is Some(_) {
    None
  } else {
    Some(value.to_owned())
  }
}

// The first `name=value` parameter of the first element of a `Forwarded`
// header, together with whether a parameter with that name appeared at all.
// A present but malformed parameter yields `(true, None)`; an absent one
// yields `(false, None)`. Parameter names are case-insensitive and values may
// be quoted (RFC 7239). Only the first element is considered because it
// describes the original client; later elements describe intermediate
// proxies.

///|
fn first_forwarded_parameter_with_presence(
  headers : Map[@http.CaseInsensitiveString, String],
  name : String,
) -> (Bool, String?) {
  let value = match headers.get(@http.CaseInsensitiveString("forwarded")) {
    Some(value) => value
    None => return (false, None)
  }
  let value = trim_header_ows(value[:])
  let element = match find_delimiter_outside_quotes(value, 0x2C) {
    Some(index) => value[:index]
    None => value
  }
  let mut start = 0
  let len = element.length()
  while start <= len {
    let rest = element[start:]
    let end = match find_delimiter_outside_quotes(rest, 0x3B) {
      Some(index) => index
      None => rest.length()
    }
    let param = rest[:end]
    match find_delimiter_outside_quotes(param, 0x3D) {
      Some(equals) => {
        let key = trim_header_ows(param[:equals])
        if key.to_owned().to_lower() == name {
          return (true, unquote_forwarded_value(param[equals + 1:]))
        }
      }
      None =>
        // A bare parameter name is malformed but still claims the parameter.
        if trim_header_ows(param).to_owned().to_lower() == name {
          return (true, None)
        }
    }
    if end >= rest.length() {
      break
    }
    start = start + end + 1
  }
  (false, None)
}

///|
fn first_forwarded_parameter(
  headers : Map[@http.CaseInsensitiveString, String],
  name : String,
) -> String? {
  first_forwarded_parameter_with_presence(headers, name).1
}

// The first comma-separated token of a header value, trimmed of OWS. Used for
// the de-facto `X-Forwarded-*` headers, where the first value describes the
// original client.

///|
fn first_header_token(
  headers : Map[@http.CaseInsensitiveString, String],
  name : String,
) -> String? {
  match headers.get(@http.CaseInsensitiveString(name)) {
    Some(value) => {
      let value = trim_header_ows(value[:])
      let token = match find_delimiter_outside_quotes(value, 0x2C) {
        Some(index) => value[:index]
        None => value
      }
      match unquote_forwarded_value(token) {
        Some(token) => {
          let token = trim_header_ows(token[:])
          if token.length() == 0 {
            None
          } else {
            Some(token.to_owned())
          }
        }
        None => None
      }
    }
    None => None
  }
}

// The original host from `Forwarded#host`, when it is syntactically usable.

///|
fn forwarded_host(
  headers : Map[@http.CaseInsensitiveString, String],
) -> String? {
  match first_forwarded_parameter(headers, "host") {
    Some(value) => {
      let value = trim_header_ows(value[:])
      if value.length() == 0 {
        None
      } else {
        match split_host_authority(value.to_owned(), 80) {
          Some((_, port)) if port >= 0 => Some(value.to_owned())
          _ => None
        }
      }
    }
    None => None
  }
}

// The original host from `X-Forwarded-Host`, when it is syntactically usable.

///|
fn x_forwarded_host(
  headers : Map[@http.CaseInsensitiveString, String],
) -> String? {
  match first_header_token(headers, "x-forwarded-host") {
    Some(value) =>
      match split_host_authority(value, 80) {
        Some((_, port)) if port >= 0 => Some(value)
        _ => None
      }
    None => None
  }
}

// The original host advertised by a reverse proxy. `Forwarded` is the
// standardized header and takes precedence over `X-Forwarded-Host`.

///|
fn effective_forwarded_host(
  headers : Map[@http.CaseInsensitiveString, String],
) -> String? {
  match forwarded_host(headers) {
    Some(value) => Some(value)
    None => x_forwarded_host(headers)
  }
}

///|
fn normalize_forwarded_proto(value : String) -> String? {
  let value = trim_header_ows(value[:]).to_owned().to_lower()
  if value == "http" || value == "https" {
    Some(value)
  } else {
    None
  }
}

// The original request scheme from `Forwarded#proto` or `X-Forwarded-Proto`.
// Only HTTP schemes are meaningful for an HTTP span.

///|
fn forwarded_proto(
  headers : Map[@http.CaseInsensitiveString, String],
) -> String? {
  let forwarded = match first_forwarded_parameter(headers, "proto") {
    Some(value) => normalize_forwarded_proto(value)
    None => None
  }
  match forwarded {
    Some(value) => Some(value)
    None =>
      match first_header_token(headers, "x-forwarded-proto") {
        Some(value) => normalize_forwarded_proto(value)
        None => None
      }
  }
}

// The scheme of the original client request when a reverse proxy advertises
// it, otherwise the scheme of the immediate request. The semantic conventions
// prefer the original scheme so that client and server spans agree when TLS is
// terminated at a proxy.

///|
fn effective_request_scheme(
  headers : Map[@http.CaseInsensitiveString, String],
  path : String,
) -> String {
  match forwarded_proto(headers) {
    Some(value) => value
    None => request_target_scheme(path)
  }
}

// Whether `text` is a URI IP literal (`IPv4address` or `IPv6address`, with an
// optional zone identifier for the latter). IP addresses follow the RFC 3986
// grammar used by the request-target and `Host` parsers rather than the more
// permissive socket parser, which also accepts legacy forms such as
// `0x7f.0.0.1` and leading-zero octets.

///|
fn is_forwarded_ip_literal(text : StringView) -> Bool {
  let len = text.length()
  if len == 0 {
    return false
  }
  let first = text.unsafe_get(0).to_int()
  if first == 0x76 || first == 0x56 {
    // RFC 7239 `for` allows IPv4 and IPv6 literals only; IPvFuture is valid
    // in a URI authority but not as a `Forwarded` node identifier.
    return false
  }
  if text.find(":") is Some(_) {
    is_bracketed_ip_literal(text)
  } else {
    is_ipv4_literal(text)
  }
}

// Parse the port of a `Forwarded#for` / `X-Forwarded-For` node. RFC 7239 uses
// the RFC 7230 `port` rule (`1*5DIGIT`), so a longer run of digits is
// malformed even when its numeric value fits in the port range (for example
// `000001`).

///|
fn parse_forwarded_port(text : StringView) -> Int32 {
  if text.length() > 5 {
    return -1
  }
  parse_port(text)
}

///|
fn is_obfuscated_port(text : StringView) -> Bool {
  // RFC 7239 `obfport` is `_` followed by one or more allowed characters, so
  // the underscore alone is not a valid obfuscated port.
  let len = text.length()
  if len < 2 || text.unsafe_get(0).to_int() != 0x5F {
    return false
  }
  let mut i = 1
  while i < len {
    let code = text.unsafe_get(i).to_int()
    if (code >= 0x30 && code <= 0x39) ||
      (code >= 0x41 && code <= 0x5A) ||
      (code >= 0x61 && code <= 0x7A) ||
      code == 0x2D ||
      code == 0x2E ||
      code == 0x5F {
      i = i + 1
      continue
    }
    return false
  }
  true
}

// Parse a `Forwarded#for` / `X-Forwarded-For` node identifier into the client
// address and, when present, its numeric port. RFC 7239 also allows an
// obfuscated port, which cannot populate `client.port` but does not hide the
// address. Only IP literals are accepted: RFC 7239 also allows obfuscated
// identifiers and `unknown`, which cannot populate `client.address`.
// `allow_unbracketed_ipv6` keeps the de-facto `X-Forwarded-For` leniency while
// the standardized `Forwarded` header can enforce RFC 7239's bracketed IPv6
// form.

///|
fn parse_forwarded_node_with_options(
  value : String,
  allow_unbracketed_ipv6 : Bool,
) -> (String, Int32?)? {
  let value = trim_header_ows(value[:])
  if value.length() == 0 {
    return None
  }
  if value.has_prefix("[") {
    let close = match value.find("]") {
      Some(index) => index
      None => return None
    }
    let address = value[1:close].to_owned()
    // RFC 7239 allows bracketed IPv6 literals only; an IPv4 address is
    // written without brackets. Treating `[192.0.2.1]` as a valid node would
    // accept a malformed forwarding header.
    if address.length() == 0 ||
      address.find(":") is None ||
      !is_forwarded_ip_literal(address[:]) {
      return None
    }
    let rest = value[close + 1:]
    if rest.length() == 0 {
      return Some((address, None))
    }
    if !rest.has_prefix(":") {
      return None
    }
    let port_text = rest[1:]
    if port_text.length() == 0 {
      return None
    }
    let port = parse_forwarded_port(port_text)
    if port < 0 {
      if is_obfuscated_port(port_text) {
        return Some((address, None))
      }
      return None
    }
    Some((address, Some(port)))
  } else {
    let mut colons = 0
    let mut i = 0
    while i < value.length() {
      if value.unsafe_get(i).to_int() == 0x3A {
        colons = colons + 1
      }
      i = i + 1
    }
    if colons > 1 {
      // A bare IPv6 literal without a port is common in X-Forwarded-For, but
      // RFC 7239 requires IPv6 literals in `Forwarded#for` to be bracketed.
      // An IPv6 address with a port must use the bracketed form handled above.
      if !allow_unbracketed_ipv6 {
        return None
      }
      let address = value.to_owned()
      if !is_forwarded_ip_literal(value) {
        return None
      }
      Some((address, None))
    } else if colons == 1 {
      let colon = match value.find(":") {
        Some(index) => index
        None => return None
      }
      let address = value[:colon].to_owned()
      if address.length() == 0 || !is_ipv4_literal(address[:]) {
        return None
      }
      let port_text = value[colon + 1:]
      if port_text.length() == 0 {
        return None
      }
      let port = parse_forwarded_port(port_text)
      if port < 0 {
        if is_obfuscated_port(port_text) {
          return Some((address, None))
        }
        return None
      }
      Some((address, Some(port)))
    } else {
      let address = value.to_owned()
      if !is_forwarded_ip_literal(value) {
        return None
      }
      Some((address, None))
    }
  }
}

// A de-facto `X-Forwarded-For` node, where bare IPv6 is common.

///|
fn parse_forwarded_node(value : String) -> (String, Int32?)? {
  parse_forwarded_node_with_options(value, true)
}

// A standardized `Forwarded#for` node, where RFC 7239 requires bracketed
// IPv6 literals.

///|
fn parse_forwarded_for_node(value : String) -> (String, Int32?)? {
  parse_forwarded_node_with_options(value, false)
}

///|
fn x_forwarded_for(
  headers : Map[@http.CaseInsensitiveString, String],
) -> (String, Int32?)? {
  match first_header_token(headers, "x-forwarded-for") {
    Some(value) => parse_forwarded_node(value)
    None => None
  }
}

// The original client advertised by a reverse proxy. A `Forwarded` header with
// an unusable `for` parameter is authoritative: it must not fall through to
// `X-Forwarded-For`, which the client could have supplied.

///|
fn effective_forwarded_client(
  headers : Map[@http.CaseInsensitiveString, String],
) -> (String, Int32?)? {
  match headers.get(@http.CaseInsensitiveString("forwarded")) {
    Some(_) => {
      let (present, value) = first_forwarded_parameter_with_presence(
        headers, "for",
      )
      if present {
        // A malformed value is still authoritative: `None` suppresses the
        // `X-Forwarded-For` fallback instead of trusting a client-supplied
        // value.
        match value {
          Some(value) => parse_forwarded_for_node(value)
          None => None
        }
      } else {
        x_forwarded_for(headers)
      }
    }
    None => x_forwarded_for(headers)
  }
}

// The authority of the `Host` header, with any userinfo removed. A Host header
// must not contain userinfo, but a malformed or hostile request may still send
// it; credentials must never reach `server.address`.

///|
fn host_header_authority(
  headers : Map[@http.CaseInsensitiveString, String],
) -> String? {
  match headers.get(@http.CaseInsensitiveString("host")) {
    Some(value) => {
      let value = trim_header_ows(value[:])
      match value.rev_find("@") {
        Some(index) =>
          if index + 1 >= value.length() {
            None
          } else {
            Some(value[index + 1:].to_owned())
          }
        None => if value.length() == 0 { None } else { Some(value.to_owned()) }
      }
    }
    None => None
  }
}

///|
fn set_host_attributes(
  attributes : Map[String, @sdk.AttributeValue],
  headers : Map[@http.CaseInsensitiveString, String],
  path : String,
) -> Unit {
  // The original host advertised by a reverse proxy takes precedence over the
  // request's own authority and Host header (HTTP semantic conventions,
  // "Setting server.address and server.port attributes").
  // With an absolute-form request target the authority of the target wins
  // over the Host header (RFC 9112 also requires servers to ignore Host in
  // that case). An absolute-form target with an empty authority therefore has
  // no server address; falling back to Host would use a header the request
  // told us to ignore.
  let host : String? = match effective_forwarded_host(headers) {
    Some(host) => Some(host)
    None =>
      match absolute_target_authority(path) {
        Some(authority) => Some(authority)
        None =>
          if is_absolute_target(path) {
            None
          } else {
            host_header_authority(headers)
          }
      }
  }
  match host {
    Some(host) => {
      // The authority may omit the port (`Host: example.com`) or carry an
      // empty port (`Host: example.com:`). In both cases the scheme's default
      // port is the port actually used, and the semantic conventions require
      // `server.port` whenever `server.address` is recorded.
      let default_port = if effective_request_scheme(headers, path) == "https" {
        443
      } else {
        80
      }
      match split_host_authority(host, default_port) {
        Some((address, port)) =>
          if address != "" {
            attributes.set(@sdk.SERVER_ADDRESS, @sdk.StringValue(address))
            // `-1` marks an invalid explicit port; an absent or empty port
            // uses the scheme default, and an explicit port 0 is valid.
            if port >= 0 {
              attributes.set(@sdk.SERVER_PORT, @sdk.IntValue(port.to_int64()))
            }
          }
        None => ()
      }
    }
    None => ()
  }
}

// The attributes known before the server span starts. Passing them at span
// creation makes them available to samplers, as the HTTP semantic conventions
// require for `http.request.method` and the request URL/server attributes.

///|
fn initial_server_attributes(
  request : @http.Request,
  path_query : (String, String),
  client_address : String?,
  client_port : Int32?,
) -> Map[String, @sdk.AttributeValue] {
  let attributes : Map[String, @sdk.AttributeValue] = Map([], capacity=13)
  attributes.set(@sdk.HTTP_REQUEST_METHOD, method_attribute_value(request.meth))
  attributes.set(
    @sdk.URL_SCHEME,
    @sdk.StringValue(effective_request_scheme(request.headers, request.path)),
  )
  attributes.set(@sdk.NETWORK_TRANSPORT, transport_tcp)
  attributes.set(@sdk.NETWORK_PROTOCOL_NAME, protocol_name_http)
  // `moonbitlang/async/http` speaks HTTP/1.1 only.
  attributes.set(@sdk.NETWORK_PROTOCOL_VERSION, protocol_version_http_1_1)
  let (path, query) = path_query
  attributes.set(@sdk.URL_PATH, @sdk.StringValue(path))
  let query = @sdk.redact_sensitive_query_string(query)
  if query != "" {
    attributes.set(@sdk.URL_QUERY, @sdk.StringValue(query))
  }
  set_host_attributes(attributes, request.headers, request.path)
  // `network.peer.*` always describes the immediate TCP peer. `client.address`
  // prefers the original client advertised by a reverse proxy, falling back to
  // that peer when no usable forwarding information is present.
  match client_address {
    Some(address) => {
      attributes.set(@sdk.NETWORK_PEER_ADDRESS, @sdk.StringValue(address))
      match client_port {
        Some(port) =>
          attributes.set(@sdk.NETWORK_PEER_PORT, @sdk.IntValue(port.to_int64()))
        None => ()
      }
    }
    None => ()
  }
  match effective_forwarded_client(request.headers) {
    Some((address, port)) => {
      attributes.set(@sdk.CLIENT_ADDRESS, @sdk.StringValue(address))
      // A forwarded address without a port must not be paired with the peer's
      // port: `client.port` describes whichever client was captured above.
      match port {
        Some(port) =>
          attributes.set(@sdk.CLIENT_PORT, @sdk.IntValue(port.to_int64()))
        None => ()
      }
    }
    None =>
      match client_address {
        Some(address) => {
          attributes.set(@sdk.CLIENT_ADDRESS, @sdk.StringValue(address))
          match client_port {
            Some(port) =>
              attributes.set(@sdk.CLIENT_PORT, @sdk.IntValue(port.to_int64()))
            None => ()
          }
        }
        None => ()
      }
  }
  match request.headers.get(@http.CaseInsensitiveString("user-agent")) {
    Some(agent) =>
      attributes.set(
        @sdk.USER_AGENT_ORIGINAL,
        @sdk.StringValue(trim_header_ows(agent[:]).to_owned()),
      )
    None => ()
  }
  match request_body_size(request.headers) {
    Some(size) =>
      if size > 0L {
        attributes.set(@sdk.HTTP_REQUEST_BODY_SIZE, @sdk.IntValue(size))
      }
    None => ()
  }
  attributes
}

///|
fn end_span(span : @sdk.SpanSdk?) -> Unit {
  match span {
    Some(value) => value.end()
    None => ()
  }
}

// An instrumented server request: the request, its body, the connection to
// respond on, the SERVER span and the tracer that created it (both absent when
// tracing is disabled).

///|
pub(all) struct ServerCall {
  request : @http.Request
  body : &@io.Reader
  connection : @http.ServerConnection
  span : @sdk.SpanSdk?
  tracer : @sdk.Tracer?
  // `(path, query)` split of the request target, computed on first use and
  // shared by `path` and `query`.
  mut path_query : (String, String)?
  // Whether `respond` has completely sent a response for this request.
  mut responded : Bool
  // Whether a response attempt has started. Set before the first await so a
  // concurrent `respond` cannot interleave a second response head or replace
  // the first attempt's span status and captured headers.
  priv mut responding : Bool
  // Whether the connection was closed by `respond` (`Connection: close`) or
  // by `close_connection`.
  mut connection_closed : Bool
  // Headers actually sent by the first response attempt, retained so optional
  // response header capture can run after required error attributes.
  priv mut pending_response_headers : @http.Headers?
}

// Upper-case HTTP method of the request.

///|
pub fn ServerCall::http_method(self : ServerCall) -> String {
  http_method_name(self.request.meth)
}

// Request path, without the query string.

///|
pub fn ServerCall::path(self : ServerCall) -> String {
  self.path_and_query().0
}

// Request query string, without the leading `?`.

///|
pub fn ServerCall::query(self : ServerCall) -> String {
  self.path_and_query().1
}

///|
fn ServerCall::path_and_query(self : ServerCall) -> (String, String) {
  match self.path_query {
    Some(pair) => pair
    None => {
      let pair = split_path_query(self.request.path)
      self.path_query = Some(pair)
      pair
    }
  }
}

// Look up a request header by name.

///|
pub fn ServerCall::header(self : ServerCall, name : String) -> String? {
  self.request.headers.get(@http.CaseInsensitiveString(name))
}

// The span context of the SERVER span, if tracing is enabled.

///|
pub fn ServerCall::span_context(self : ServerCall) -> @api.SpanContext? {
  match self.span {
    Some(span) => Some(span.context())
    None => None
  }
}

// Record the matched route on the SERVER span. Following the HTTP semantic
// conventions the span is renamed to `METHOD route` and the route is stored as
// the `http.route` attribute. Returns `false` when tracing is disabled.

///|
pub fn ServerCall::set_route(self : ServerCall, route : String) -> Bool {
  match self.span {
    Some(span) => {
      // `http.route` describes a matched route. An empty or whitespace-only
      // value means that no route could be matched, so leave the span name and
      // attributes unchanged instead of recording an empty route or renaming
      // the span to `"METHOD "`. Surrounding OWS is not part of a route, so a
      // padded match is recorded in its normalized form. The return value still
      // reports whether tracing is enabled.
      let route = route.trim().to_owned()
      if route != "" {
        span.set_attribute(@sdk.HTTP_ROUTE, @sdk.StringValue(route))
        span.update_name(http_method_name(self.request.meth) + " " + route)
      }
      true
    }
    None => false
  }
}

// Start a child span of the SERVER span, explicitly parented to the request.
// Returns `None` when tracing is disabled.

///|
pub fn ServerCall::start_span(
  self : ServerCall,
  name : String,
  kind? : @api.SpanKind,
  attributes? : Map[String, @sdk.AttributeValue],
  links? : Array[@sdk.SpanLink],
) -> @sdk.SpanSdk? {
  match (self.tracer, self.span) {
    (Some(tracer), Some(server_span)) =>
      Some(
        tracer.start_span(
          name,
          kind?,
          parent=server_span.context(),
          attributes?,
          links?,
        ),
      )
    _ => None
  }
}

///|
fn is_http_ows(c : Char) -> Bool {
  c == ' ' || c == '\t'
}

// Whether the five code units at `start` spell `close` ignoring ASCII case.

///|
fn is_close_token_at(value : String, start : Int32) -> Bool {
  (value.unsafe_get(start).to_int() | 32) == 99 &&
  (value.unsafe_get(start + 1).to_int() | 32) == 108 &&
  (value.unsafe_get(start + 2).to_int() | 32) == 111 &&
  (value.unsafe_get(start + 3).to_int() | 32) == 115 &&
  (value.unsafe_get(start + 4).to_int() | 32) == 101
}

// Whether a comma-separated `Connection` header value contains the token
// `close` (case-insensitive, optional whitespace ignored). Equivalent to
// `value.split(",")` plus `trim`/`to_lower`.

///|
fn has_close_token(value : String) -> Bool {
  let len = value.length()
  let mut start = 0
  while start <= len {
    let mut token_start = start
    while token_start < len &&
          is_http_ows(value.unsafe_get(token_start).unsafe_to_char()) {
      token_start = token_start + 1
    }
    let mut end = token_start
    while end < len && value.unsafe_get(end).unsafe_to_char() != ',' {
      end = end + 1
    }
    let mut token_end = end
    while token_end > token_start &&
          is_http_ows(value.unsafe_get(token_end - 1).unsafe_to_char()) {
      token_end = token_end - 1
    }
    if token_end - token_start == 5 && is_close_token_at(value, token_start) {
      return true
    }
    if end >= len {
      return false
    }
    start = end + 1
  }
  false
}

// Whether the request asked for the connection to be closed once the
// response has been sent (`Connection: close`). Handlers that bypass
// `respond` can use this to decide whether to call
// `ServerCall::close_connection` themselves.

///|
pub fn ServerCall::connection_close_requested(self : ServerCall) -> Bool {
  match self.request.headers.get(@http.CaseInsensitiveString("connection")) {
    Some(value) => has_close_token(value)
    None => false
  }
}

// Close the underlying connection after the current response. The server loop
// then stops reading requests from this connection. Safe to call multiple
// times.

///|
pub fn ServerCall::close_connection(self : ServerCall) -> Unit {
  if self.responded {
    // The response is already on the wire, so the connection can be closed
    // immediately.
    self.connection.close()
  }
  // Before the response is sent, the close is deferred to `respond`: closing
  // the socket first would make the response impossible to send.
  self.connection_closed = true
}

// Replace unpaired UTF-16 surrogates with U+FFFD so that a response body can
// always be encoded as UTF-8. Well-formed strings are returned unchanged.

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

// Number of UTF-8 bytes a string encodes to.
// Surrogate pairs count as one four-byte character.

///|
fn utf8_byte_length(value : String) -> Int32 {
  let len = value.length()
  let mut total = 0
  let mut i = 0
  while i < len {
    let unit = value.unsafe_get(i).to_int()
    if unit < 0x80 {
      total = total + 1
    } else if unit < 0x800 {
      total = total + 2
    } else if unit >= 0xD800 &&
      unit <= 0xDBFF &&
      i + 1 < len &&
      value.unsafe_get(i + 1).to_int() >= 0xDC00 &&
      value.unsafe_get(i + 1).to_int() <= 0xDFFF {
      total = total + 4
      i = i + 1
    } else {
      total = total + 3
    }
    i = i + 1
  }
  total
}

// Whether the async HTTP transport treats this response as carrying no body.
// This is slightly narrower than `body_allowed` below: the transport does not
// suppress a body for 205, while this instrumentation does.

///|
fn response_body_suppressed(
  request_method : @http.RequestMethod,
  status_code : Int32,
) -> Bool {
  match (request_method, status_code) {
    (Head, _) => true
    (Connect, 200..<300) => true
    (_, 100..<200 | 204 | 304) => true
    _ => false
  }
}

// Whether this instrumentation writes the optional response body.

///|
fn response_body_allowed(
  request_method : @http.RequestMethod,
  status_code : Int32,
) -> Bool {
  match (request_method, status_code) {
    (Head, _) => false
    (Connect, 200..<300) => false
    (_, 100..<200 | 204 | 205 | 304) => false
    _ => true
  }
}

// Whether a code unit is an HTTP token character (RFC 9110 `tchar`), matching
// the validation the async HTTP transport applies to response header names.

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

// Whether the transport can use this `Content-Length` value to frame a
// response. The transport trims the value and requires one or more ASCII
// digits; a value with a sign, digit separator or prefix would make
// `send_response` raise instead of describing a body. The count must also fit
// in a non-negative `Int64`.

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
// same digit-only grammar as response framing applies, and the value must fit
// in a non-negative `Int32`, matching the client instrumentation.

///|
fn declared_response_body_size(value : String) -> Int64? {
  if !is_usable_content_length(value) {
    return None
  }
  match
    (Some(@string.parse_int64(value.trim(), radix=10)) catch { _ => None }) {
    Some(size) if size >= 0L && size <= 2147483647L => Some(size)
    _ => None
  }
}

// RFC 9110 section 8.6 forbids `Content-Length` on 1xx and 204 responses and
// on successful (2xx) responses to CONNECT requests, regardless of the value.

///|
fn response_forbids_content_length(
  request_method : @http.RequestMethod,
  status_code : Int32,
) -> Bool {
  match (request_method, status_code) {
    (Connect, 200..<300) => true
    (_, 100..<200 | 204) => true
    _ => false
  }
}

// Whether a response must not send this `Content-Length`: either RFC 9110
// forbids it for the status, or the transport cannot use the value to frame
// the body.

///|
fn drop_response_content_length(
  request_method : @http.RequestMethod,
  status_code : Int32,
  value : String,
) -> Bool {
  response_forbids_content_length(request_method, status_code) ||
  !is_usable_content_length(value)
}

///|
fn has_valid_content_length(headers : @http.Headers) -> Bool {
  match headers.get(@http.CaseInsensitiveString("content-length")) {
    Some(value) => is_usable_content_length(value)
    None => false
  }
}

// Reconstruct the response headers that the async HTTP transport actually
// writes. It filters invalid names, drops `Transfer-Encoding`, strips CR/LF
// from values and, when the handler did not give a usable `Content-Length`,
// adds `Transfer-Encoding: chunked` for a written body or `Content-Length: 0`
// for an empty one. Header capture must describe this wire form rather than
// the handler's pre-send map.

///|
fn wire_response_headers(
  headers : @http.Headers,
  request_method : @http.RequestMethod,
  status_code : Int32,
  body_written : Bool,
) -> @http.Headers {
  let out : @http.Headers = Map(
    [],
    capacity=map_capacity_for_entries(headers.length() + 1),
  )
  for key, value in headers {
    let name = key.to_string()
    if !is_valid_http_header_name(name) {
      continue
    }
    let lower_name = name.to_lower()
    if lower_name == "transfer-encoding" {
      continue
    }
    if lower_name == "content-length" &&
      drop_response_content_length(request_method, status_code, value) {
      continue
    }
    out.set(key, sanitize_wire_header_value(value))
  }
  if !response_body_suppressed(request_method, status_code) &&
    !has_valid_content_length(headers) {
    if body_written {
      out.set(@http.CaseInsensitiveString("transfer-encoding"), "chunked")
    } else {
      out.set(@http.CaseInsensitiveString("content-length"), "0")
    }
  }
  out
}

// Send a response and record `http.response.status_code` and
// `http.response.body.size` on the SERVER span. 5xx responses set the span
// status to `Error`. The body, when present, is written before the response
// is ended. When the request carried `Connection: close`, the connection is
// closed after the response, as required by HTTP/1.1. A request has exactly
// one final response, so calls after the first `respond` starts are ignored.

///|
pub async fn ServerCall::respond(
  self : ServerCall,
  status_code : Int32,
  reason? : String,
  body? : String,
  headers? : Map[String, String],
) -> Unit {
  // A request has exactly one final response. A second `respond`, including
  // one that runs while the first is suspended on I/O, must not put another
  // response head on the wire, where it would be read as the response to the
  // next request on a keep-alive connection. Keep the first response (and the
  // span attributes it recorded) instead of corrupting the stream.
  if self.responded || self.responding {
    return
  }
  self.responding = true
  let extra_headers : @http.Headers = match headers {
    Some(values) =>
      Map([], capacity=map_capacity_for_entries(values.length() + 1))
    None => Map([], capacity=2)
  }
  match headers {
    Some(values) =>
      for key, value in values {
        // Header strings are written as UTF-8 by the transport; replace
        // unpaired surrogates instead of aborting the connection task.
        let name = sanitize_utf16_surrogates(key)
        let value = sanitize_utf16_surrogates(value)
        // The transport parses `Content-Length` to choose its framing and
        // aborts the response task when the count is negative or malformed.
        // Drop an unusable value and let the transport add valid framing.
        // RFC 9110 also forbids the header on 1xx, 204, and successful
        // CONNECT responses, where it cannot describe a body.
        if name.to_lower() == "content-length" &&
          drop_response_content_length(self.request.meth, status_code, value) {
          continue
        }
        extra_headers.set(@http.CaseInsensitiveString(name), value)
      }
    None => ()
  }
  let close_requested = self.connection_close_requested()
  // A handler may have requested the close before sending the response; the
  // socket must stay open until the response has been written.
  let mut close_after_response = close_requested || self.connection_closed
  match extra_headers.get(@http.CaseInsensitiveString("connection")) {
    Some(value) =>
      if has_close_token(sanitize_wire_header_value(value)) {
        close_after_response = true
      }
    None => ()
  }
  if close_after_response {
    // Announce the close on every path that will close the socket: a request
    // `Connection: close`, a response header containing the token, or a
    // handler that called `close_connection`. Without this header an HTTP/1.1
    // client may try to reuse a connection the server is about to close.
    extra_headers.set(@http.CaseInsensitiveString("connection"), "close")
  }
  let body_allowed = response_body_allowed(self.request.meth, status_code)
  let response_content_length = match body {
    Some(text) => utf8_byte_length(sanitize_utf16_surrogates(text)).to_int64()
    None => 0L
  }
  if body_allowed {
    match extra_headers.get(@http.CaseInsensitiveString("content-length")) {
      Some(value) => {
        let declared_length = @string.parse_int64(value.trim(), radix=10) catch {
          _ => -1L
        }
        if declared_length >= 0L && declared_length != response_content_length {
          extra_headers.set(
            @http.CaseInsensitiveString("content-length"),
            response_content_length.to_string(),
          )
        }
      }
      None => ()
    }
  }
  let body_written = body_allowed && response_content_length > 0L
  if !body_allowed && !response_body_suppressed(self.request.meth, status_code) {
    // The transport does not suppress the body of a 205 response, while this
    // instrumentation does. Force a zero length so the transport does not
    // wait for bytes that will never be written, and so header capture
    // describes the response that is actually sent.
    extra_headers.set(@http.CaseInsensitiveString("content-length"), "0")
  }
  // A HEAD response has no payload, but the HTTP semantic conventions define
  // its body size as the `Content-Length` header, which describes the
  // representation a GET would return. The transport keeps that header for
  // HEAD but suppresses the body, so use the surviving valid value.
  let response_body_size : Int64? = if body_allowed {
    if response_content_length > 0L {
      Some(response_content_length)
    } else {
      None
    }
  } else if self.request.meth is Head {
    match extra_headers.get(@http.CaseInsensitiveString("content-length")) {
      Some(value) =>
        match declared_response_body_size(value) {
          Some(size) if size > 0L => Some(size)
          _ => None
        }
      None => None
    }
  } else {
    None
  }
  // Record the required status, error and response body size attributes before
  // optional header capture, so captured headers cannot consume the attribute
  // budget reserved for the semantic conventions. Record them before sending
  // as well: a client may disconnect during the write, and the status the
  // server attempted to send must survive that failure.
  match self.span {
    Some(span) => {
      span.set_attribute(
        @sdk.HTTP_RESPONSE_STATUS_CODE,
        @sdk.IntValue(status_code.to_int64()),
      )
      if status_code >= 500 {
        let status_text = status_code.to_string()
        span.set_attribute(@sdk.ERROR_TYPE, @sdk.StringValue(status_text))
        span.set_status(@api.StatusCode::Error)
      }
      match response_body_size {
        Some(size) =>
          span.set_attribute(@sdk.HTTP_RESPONSE_BODY_SIZE, @sdk.IntValue(size))
        None => ()
      }
    }
    None => ()
  }
  self.pending_response_headers = Some(
    wire_response_headers(
      extra_headers,
      self.request.meth,
      status_code,
      body_written,
    ),
  )
  self.connection.send_response(
    status_code,
    sanitize_utf16_surrogates(reason.unwrap_or(status_reason(status_code))),
    extra_headers~,
  )
  match body {
    Some(text) =>
      if body_allowed {
        // An unpaired surrogate cannot be encoded as UTF-8 by the transport;
        // substitute U+FFFD instead of aborting the connection task.
        let response_body = sanitize_utf16_surrogates(text)
        self.connection.write(response_body)
      }
    None => ()
  }
  self.connection.end_response()
  self.responded = true
  if close_after_response || self.connection_closed {
    self.connection.close()
    self.connection_closed = true
  }
}

// Run an HTTP server that traces every request. The address of the TCP peer
// of each connection is recorded as `client.address`/`client.port` on the
// SERVER span. The handler receives a `ServerCall` and is responsible for
// sending exactly one response (usually via `ServerCall::respond`).

///|
pub async fn run_server(
  addr : @socket.Addr,
  handler : async (ServerCall) -> Unit,
  tracer? : @sdk.Tracer,
  allow_failure? : Bool,
  max_connections? : Int32,
) -> Unit {
  run_server_with_client_address(
    addr,
    handler,
    tracer?,
    allow_failure?,
    max_connections?,
  )
}

// Like `run_server`, but on an already constructed server (for example one
// bound to port 0 whose actual port was read from `server.addr`). The server
// is closed when the accept loop stops. The address of the TCP peer of each
// connection is recorded as `client.address` / `client.port` on the SERVER
// span.

///|
pub async fn run_server_on(
  server : @http.Server,
  handler : async (ServerCall) -> Unit,
  tracer? : @sdk.Tracer,
  allow_failure? : Bool,
  max_connections? : Int32,
) -> Unit {
  let active_tracer : @sdk.Tracer? = match tracer {
    Some(value) => Some(value)
    None => default_tracer()
  }
  // Match `@http.Server::run_forever`: connection failures (including a client
  // that disconnects after a response) are contained to that connection
  // unless the caller explicitly asks for failures to abort the server.
  let tolerate_failures = match allow_failure {
    Some(value) => value
    None => true
  }
  run_server_on_with_captures(
    server,
    handler,
    active_tracer,
    tolerate_failures,
    max_connections,
    None,
    None,
  )
}

///|
async fn run_server_on_with_captures(
  server : @http.Server,
  handler : async (ServerCall) -> Unit,
  active_tracer : @sdk.Tracer?,
  tolerate_failures : Bool,
  max_connections : Int32?,
  request_capture : @http_header_capture.HeaderCapture?,
  response_capture : @http_header_capture.HeaderCapture?,
) -> Unit {
  let connection_limit : @async.Semaphore? = match max_connections {
    Some(value) => Some(@async.Semaphore(value))
    None => None
  }
  defer server.close()
  @async.with_task_group() <| group => {
    for ;; {
      match connection_limit {
        Some(limit) => limit.acquire()
        None => ()
      }
      let (connection, peer_addr) = server.accept()
      let client_address = client_host_string(peer_addr)
      let client_port = peer_addr.port()
      group.spawn_bg(allow_failure=tolerate_failures) <| () => {
        defer connection.close()
        match connection_limit {
          Some(limit) => {
            defer limit.release()
            serve_connection(
              connection, client_address, client_port, active_tracer, handler, request_capture,
              response_capture,
            )
          }
          None =>
            serve_connection(
              connection, client_address, client_port, active_tracer, handler, request_capture,
              response_capture,
            )
        }
      }
    }
  }
}

// Serve one request: start the SERVER span (recording the peer address as
// `client.address`/`client.port` when the connection's peer is known), install
// the extracted context while the handler runs, end the span afterwards, and
// return the `ServerCall` so the caller can inspect how the handler responded.

///|
async fn serve_call(
  request : @http.Request,
  body : &@io.Reader,
  connection : @http.ServerConnection,
  active_tracer : @sdk.Tracer?,
  handler : async (ServerCall) -> Unit,
  client_address : String?,
  client_port : Int32?,
  request_capture : @http_header_capture.HeaderCapture?,
  response_capture : @http_header_capture.HeaderCapture?,
) -> ServerCall {
  let parent_context = extract_context(request.headers)
  let parent = parent_context.span_context()
  let method_name = http_method_name(request.meth)
  let path_query = split_path_query(request.path)
  let span = match active_tracer {
    Some(tracer) =>
      Some(
        tracer.start_span(
          method_name,
          kind=@api.SpanKind::Server,
          parent?,
          attributes=initial_server_attributes(
            request, path_query, client_address, client_port,
          ),
        ),
      )
    None => None
  }
  let call : ServerCall = {
    request,
    body,
    connection,
    span,
    tracer: active_tracer,
    path_query: Some(path_query),
    responded: false,
    responding: false,
    connection_closed: false,
    pending_response_headers: None,
  }
  // Install the extracted request context for the handler even when tracing
  // is disabled: the incoming parent span and baggage remain visible, and the
  // server task's own ambient context cannot leak into the request.
  let scoped_context = match span {
    Some(server_span) => parent_context.with_span(server_span.context())
    None => parent_context
  }
  @context.with_context_async(scoped_context, async fn() {
    defer {
      match span {
        Some(server_span) => {
          match request_capture {
            Some(capture) =>
              capture.record_request(request.headers, server_span)
            None =>
              @http_header_capture.HeaderCapture::from_env(
                @http_header_capture.ENV_SERVER_REQUEST_HEADERS,
              ).record_request(request.headers, server_span)
          }
          match call.pending_response_headers {
            Some(response_headers) =>
              match response_capture {
                Some(capture) =>
                  capture.record_response(response_headers, server_span)
                None =>
                  @http_header_capture.HeaderCapture::from_env(
                    @http_header_capture.ENV_SERVER_RESPONSE_HEADERS,
                  ).record_response(response_headers, server_span)
              }
            None => ()
          }
        }
        None => ()
      }
      end_span(span)
    }
    let outcome = Ok(handler(call)) catch { error => Err(error) }
    // A handler that asked to close the connection without responding leaves
    // no response to wait for: close the socket now. (When it did respond,
    // `respond` has already closed the socket.)
    if call.connection_closed && !call.responded {
      call.connection.close()
    }
    match outcome {
      Ok(_) => call
      Err(error) => {
        match span {
          Some(server_span) => {
            let message = @debug.to_string(error)
            let existing_error_type = server_span
              .attributes()
              .get(@sdk.ERROR_TYPE)
            match existing_error_type {
              Some(_) => ()
              None =>
                server_span.set_attribute(
                  @sdk.ERROR_TYPE,
                  @sdk.StringValue(error.to_string()),
                )
            }
            server_span.set_status(@api.StatusCode::Error, description=message)
            server_span.record_exception(error, escaped=true)
          }
          None => ()
        }
        raise error
      }
    }
  })
}

// Host part of a socket address, without the port and without the IPv6
// brackets, for the `client.address` attribute.

///|
fn client_host_string(addr : @socket.Addr) -> String {
  let text = addr.to_string()
  if addr.is_ipv6() {
    match text.find("]") {
      Some(close) =>
        if text.length() > 0 && text.unsafe_get(0).unsafe_to_char() == '[' {
          text[1:close].to_owned()
        } else {
          text
        }
      None => text
    }
  } else {
    match text.rev_find(":") {
      Some(colon) => text[:colon].to_owned()
      None => text
    }
  }
}

// Read and serve requests from one server connection. The handler must
// finish exactly one response per request (usually via `ServerCall::respond`);
// when it returns without having responded, close the connection so that a
// half-written response is never followed by another request.

///|
async fn serve_connection(
  connection : @http.ServerConnection,
  client_address : String,
  client_port : Int32,
  active_tracer : @sdk.Tracer?,
  handler : async (ServerCall) -> Unit,
  request_capture : @http_header_capture.HeaderCapture?,
  response_capture : @http_header_capture.HeaderCapture?,
) -> Unit {
  for ;; {
    let request = connection.read_request()
    let call = serve_call(
      request,
      connection,
      connection,
      active_tracer,
      handler,
      Some(client_address),
      Some(client_port),
      request_capture,
      response_capture,
    )
    if call.connection_closed {
      break
    }
    if !call.responded {
      connection.close()
      break
    }
  }
}

// Like `run_server`, but the address of the peer of each TCP connection is
// recorded as `client.address` and `client.port` on the SERVER span.
//
// `@http.Server::run_forever` does not expose the peer address of a
// connection, so this entry point drives the connection loop itself with
// `@socket.TcpServer`. The handler must send exactly one response per request
// (usually via `ServerCall::respond`); when it returns without having
// responded, the connection is closed so that a half-written response is
// never followed by another request.

///|
pub async fn run_server_with_client_address(
  addr : @socket.Addr,
  handler : async (ServerCall) -> Unit,
  tracer? : @sdk.Tracer,
  allow_failure? : Bool,
  max_connections? : Int32,
) -> Unit {
  let server = @socket.TcpServer(addr)
  run_server_with_client_address_on(
    server,
    handler,
    tracer?,
    allow_failure?,
    max_connections?,
  )
}

// Like `run_server_with_client_address`, but on an already constructed TCP
// server (for example one bound to port 0 whose actual port was read from
// `server.addr`). The server is closed when `run_forever` returns.

///|
pub async fn run_server_with_client_address_on(
  server : @socket.TcpServer,
  handler : async (ServerCall) -> Unit,
  tracer? : @sdk.Tracer,
  allow_failure? : Bool,
  max_connections? : Int32,
) -> Unit {
  let active_tracer : @sdk.Tracer? = match tracer {
    Some(value) => Some(value)
    None => default_tracer()
  }
  server.run_forever(allow_failure?, max_connections?) <| ((tcp, peer_addr) => {
    let connection = @http.ServerConnection::new(tcp)
    serve_connection(
      connection,
      client_host_string(peer_addr),
      peer_addr.port(),
      active_tracer,
      handler,
      None,
      None,
    )
  })
}
