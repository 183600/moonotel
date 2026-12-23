// Pure HTTP parsing and validation helpers shared by the HTTP
// instrumentation packages. Keeping these rules in one place ensures that
// client and server spans accept and normalize URLs, hosts and header fields
// in the same way.

// Parse a non-negative decimal port. An empty value, non-digit or overflow
// beyond 65535 returns -1.

///|
pub fn parse_port(text : StringView) -> Int32 {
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
pub fn is_hex_code(code : Int32) -> Bool {
  (code >= 0x30 && code <= 0x39) ||
  (code >= 0x41 && code <= 0x46) ||
  (code >= 0x61 && code <= 0x66)
}

///|
pub fn has_invalid_reg_name_percent(text : StringView) -> Bool {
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
pub fn is_hex_group(text : StringView) -> Bool {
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
pub fn is_ipv4_octet(text : StringView) -> Bool {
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

// Validate a strict dotted-quad IPv4 literal (no leading zeros, exactly four
// octets).

///|
pub fn is_ipv4_literal(text : StringView) -> Bool {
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
pub fn count_ipv6_side_groups(
  text : StringView,
  allow_ipv4_tail : Bool,
) -> Int32 {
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
pub fn is_valid_ipv6_zone(zone : StringView) -> Bool {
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
pub fn is_ipvfuture_char(code : Int32) -> Bool {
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
pub fn is_ipvfuture_literal(text : StringView) -> Bool {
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

// Validate the host inside authority brackets: an IPv6 literal with an optional
// RFC 6874 zone identifier, or an RFC 3986 IPvFuture literal.

///|
pub fn is_bracketed_ip_literal(text : StringView) -> Bool {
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

// Trim HTTP optional whitespace (SP / HTAB only) from both ends of a header
// value.

///|
pub fn trim_header_ows(value : StringView) -> StringView {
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
  if start == 0 && end == len {
    value
  } else {
    value.clamped_view(start~, end~)
  }
}

///|
pub fn is_http_token_code(code : Int32) -> Bool {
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
pub fn is_valid_http_header_name(name : StringView) -> Bool {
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

// Remove CR and LF from a header value, mirroring the sanitization the async
// HTTP transport performs before writing a field.

///|
pub fn sanitize_wire_header_value(value : String) -> String {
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

// Whether the transport can frame a body with this Content-Length: one or more
// ASCII digits fitting in a non-negative Int64 (after trimming OWS).

///|
pub fn is_usable_content_length(value : String) -> Bool {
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
