// Package-private compatibility entry points for the shared HTTP helpers.
// Existing unit tests call several of these names directly, so the client
// package keeps its original surface while delegating the behavior to
// `internal/http_common` and `internal/text`.

///|
fn parse_port(text : StringView) -> Int32 {
  @http_common.parse_port(text)
}

///|
#warnings("-unused_value")
fn is_hex_code(code : Int32) -> Bool {
  @http_common.is_hex_code(code)
}

///|
fn has_invalid_reg_name_percent(text : StringView) -> Bool {
  @http_common.has_invalid_reg_name_percent(text)
}

///|
#warnings("-unused_value")
fn is_hex_group(text : StringView) -> Bool {
  @http_common.is_hex_group(text)
}

///|
#warnings("-unused_value")
fn is_ipv4_octet(text : StringView) -> Bool {
  @http_common.is_ipv4_octet(text)
}

///|
#warnings("-unused_value")
fn is_ipv4_literal(text : StringView) -> Bool {
  @http_common.is_ipv4_literal(text)
}

///|
#warnings("-unused_value")
fn count_ipv6_side_groups(text : StringView, allow_ipv4_tail : Bool) -> Int32 {
  @http_common.count_ipv6_side_groups(text, allow_ipv4_tail)
}

///|
#warnings("-unused_value")
fn is_valid_ipv6_zone(zone : StringView) -> Bool {
  @http_common.is_valid_ipv6_zone(zone)
}

///|
#warnings("-unused_value")
fn is_ipvfuture_char(code : Int32) -> Bool {
  @http_common.is_ipvfuture_char(code)
}

///|
#warnings("-unused_value")
fn is_ipvfuture_literal(text : StringView) -> Bool {
  @http_common.is_ipvfuture_literal(text)
}

///|
fn is_bracketed_ip_literal(text : StringView) -> Bool {
  @http_common.is_bracketed_ip_literal(text)
}

///|
fn trim_header_ows(value : StringView) -> StringView {
  @http_common.trim_header_ows(value)
}

///|
#warnings("-unused_value")
fn is_http_token_code(code : Int32) -> Bool {
  @http_common.is_http_token_code(code)
}

///|
fn is_valid_http_header_name(name : String) -> Bool {
  @http_common.is_valid_http_header_name(name[:])
}

///|
fn sanitize_wire_header_value(value : String) -> String {
  @http_common.sanitize_wire_header_value(value)
}

///|
fn is_usable_content_length(value : String) -> Bool {
  @http_common.is_usable_content_length(value)
}

///|
fn normalize_content_length(value : String) -> String {
  trim_header_ows(sanitize_wire_header_value(value)[:]).to_owned()
}

///|
fn sanitize_utf16_surrogates(value : String) -> String {
  @text.sanitize_utf16_surrogates(value)
}
