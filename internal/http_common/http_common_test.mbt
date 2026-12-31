///|
test "parse_port_accepts_digits_and_rejects_invalid_values" {
  assert_eq(@http_common.parse_port(""[:]), -1)
  assert_eq(@http_common.parse_port("0"[:]), 0)
  assert_eq(@http_common.parse_port("00000000000000000000008080"[:]), 8080)
  assert_eq(@http_common.parse_port("65535"[:]), 65535)
  assert_eq(@http_common.parse_port("65536"[:]), -1)
  assert_eq(@http_common.parse_port("999999999999999999999"[:]), -1)
  assert_eq(@http_common.parse_port("+80"[:]), -1)
  assert_eq(@http_common.parse_port("-80"[:]), -1)
  assert_eq(@http_common.parse_port("80 "[:]), -1)
  assert_eq(@http_common.parse_port("80a"[:]), -1)
}

///|
test "http_token_and_header_name_validation" {
  let token_chars : Array[Int32] = [
    0x21, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2A, 0x2B, 0x2D, 0x2E, 0x5E, 0x5F, 0x60,
    0x7C, 0x7E,
  ]
  for code in token_chars {
    assert_true(@http_common.is_http_token_code(code))
  }
  for code in 0x30..<=0x39 {
    assert_true(@http_common.is_http_token_code(code))
  }
  for code in 0x41..<=0x5A {
    assert_true(@http_common.is_http_token_code(code))
  }
  for code in 0x61..<=0x7A {
    assert_true(@http_common.is_http_token_code(code))
  }
  let separators : Array[Int32] = [
    0x20, 0x22, 0x28, 0x29, 0x2C, 0x2F, 0x3A, 0x3B, 0x3C, 0x3D, 0x3E, 0x3F, 0x40,
    0x5B, 0x5C, 0x5D, 0x7B, 0x7D, 0x7F, 0x00, 0x80, 0x100,
  ]
  for code in separators {
    assert_false(@http_common.is_http_token_code(code))
  }
  assert_true(@http_common.is_valid_http_header_name("X-Request-Id"[:]))
  assert_true(@http_common.is_valid_http_header_name("!#$%&'*+-.^_`|~"[:]))
  assert_false(@http_common.is_valid_http_header_name(""[:]))
  assert_false(@http_common.is_valid_http_header_name("bad name"[:]))
  assert_false(@http_common.is_valid_http_header_name("bad:name"[:]))
  assert_false(@http_common.is_valid_http_header_name("bad\nname"[:]))
  assert_false(@http_common.is_valid_http_header_name("café"[:]))
}

///|
test "trim_header_ows_strips_only_sp_and_htab_at_edges" {
  assert_true(@http_common.trim_header_ows("\t value \t"[:]) == "value"[:])
  assert_true(
    @http_common.trim_header_ows(" \r\nx\t "[:]).to_owned() == "\r\nx",
  )
  assert_true(@http_common.trim_header_ows(" \t "[:]).to_owned() == "")
  assert_true(@http_common.trim_header_ows(""[:]).to_owned() == "")
}

///|
test "sanitize_wire_header_value_removes_all_line_breaks" {
  assert_eq(@http_common.sanitize_wire_header_value("a\r\nb\nc\rd"), "abcd")
  assert_eq(
    @http_common.sanitize_wire_header_value("plain value"),
    "plain value",
  )
  assert_eq(@http_common.sanitize_wire_header_value(""), "")
}

///|
test "ipv4_literal_requires_strict_decimal_octets" {
  assert_true(@http_common.is_ipv4_literal("0.0.0.0"[:]))
  assert_true(@http_common.is_ipv4_literal("127.0.0.1"[:]))
  assert_true(@http_common.is_ipv4_literal("255.255.255.255"[:]))
  assert_false(@http_common.is_ipv4_literal(""[:]))
  assert_false(@http_common.is_ipv4_literal("1.2.3"[:]))
  assert_false(@http_common.is_ipv4_literal("1.2.3.4.5"[:]))
  assert_false(@http_common.is_ipv4_literal("1.2.3."[:]))
  assert_false(@http_common.is_ipv4_literal(".1.2.3"[:]))
  assert_false(@http_common.is_ipv4_literal("01.2.3.4"[:]))
  assert_false(@http_common.is_ipv4_literal("256.2.3.4"[:]))
  assert_false(@http_common.is_ipv4_literal("1.2.3.-1"[:]))
  assert_false(@http_common.is_ipv4_literal("1.2.3.a"[:]))
  assert_eq(@http_common.is_ipv4_octet("0"[:]), true)
  assert_eq(@http_common.is_ipv4_octet("255"[:]), true)
  assert_eq(@http_common.is_ipv4_octet("00"[:]), false)
  assert_eq(@http_common.is_ipv4_octet("256"[:]), false)
  assert_eq(@http_common.is_ipv4_octet(""[:]), false)
}

///|
test "bracketed_ipv6_and_ipvfuture_literals" {
  assert_true(@http_common.is_bracketed_ip_literal("::"[:]))
  assert_true(@http_common.is_bracketed_ip_literal("::1"[:]))
  assert_true(@http_common.is_bracketed_ip_literal("2001:db8::1"[:]))
  assert_true(@http_common.is_bracketed_ip_literal("1:2:3:4:5:6:7:8"[:]))
  assert_true(@http_common.is_bracketed_ip_literal("1:2:3:4:5:6:7::"[:]))
  assert_true(@http_common.is_bracketed_ip_literal("::ffff:192.0.2.128"[:]))
  assert_true(@http_common.is_bracketed_ip_literal("fe80::1%eth0"[:]))
  assert_true(@http_common.is_bracketed_ip_literal("fe80::1%25eth0"[:]))
  assert_true(@http_common.is_bracketed_ip_literal("fe80::1%eth%30"[:]))
  assert_true(@http_common.is_bracketed_ip_literal("v1.a"[:]))
  assert_true(@http_common.is_bracketed_ip_literal("V1F.x-y:z"[:]))
  assert_false(@http_common.is_bracketed_ip_literal(""[:]))
  assert_false(@http_common.is_bracketed_ip_literal("1.2.3.4"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("::1::2"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("1:2:3:4:5:6:7"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("1:2:3:4:5:6:7:8:9"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("1:2:3:4:5:6:7::8"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("::ffff:1.2.3"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("::ffff:256.1.1.1"[:]))
  assert_false(@http_common.is_bracketed_ip_literal(":1:2"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("fe80::1%"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("fe80::1%%"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("fe80::1%eth0:80"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("fe80::1%eth0%2"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("v1"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("v1."[:]))
  assert_false(@http_common.is_bracketed_ip_literal("v.abc"[:]))
  assert_true(@http_common.is_bracketed_ip_literal("v1a.abc"[:]))
  assert_false(@http_common.is_bracketed_ip_literal("v1.a%b"[:]))
}

///|
test "ipv6_side_group_counting" {
  assert_eq(@http_common.count_ipv6_side_groups(""[:], true), 0)
  assert_eq(@http_common.count_ipv6_side_groups("1:2:3"[:], false), 3)
  assert_eq(@http_common.count_ipv6_side_groups("192.0.2.1"[:], true), 2)
  assert_eq(@http_common.count_ipv6_side_groups("ffff:192.0.2.1"[:], true), 3)
  assert_eq(@http_common.count_ipv6_side_groups("192.0.2.1"[:], false), -1)
  assert_eq(@http_common.count_ipv6_side_groups(":"[:], true), -1)
  assert_eq(@http_common.count_ipv6_side_groups("1::2"[:], true), -1)
  assert_eq(@http_common.count_ipv6_side_groups("1:"[:], true), -1)
  assert_eq(@http_common.count_ipv6_side_groups(":1"[:], true), -1)
  assert_eq(@http_common.count_ipv6_side_groups("12345"[:], true), -1)
  assert_eq(@http_common.count_ipv6_side_groups("gggg"[:], true), -1)
  assert_eq(@http_common.count_ipv6_side_groups("1.2.3.4:5"[:], true), -1)
  assert_true(@http_common.is_hex_group("abcd"[:]))
  assert_true(@http_common.is_hex_group("abc"[:]))
  assert_true(@http_common.is_hex_group("1"[:]))
  assert_false(@http_common.is_hex_group("abcde"[:]))
  assert_false(@http_common.is_hex_group("abcg"[:]))
  assert_true(@http_common.is_hex_code(0x30))
  assert_true(@http_common.is_hex_code(0x41))
  assert_true(@http_common.is_hex_code(0x66))
  assert_false(@http_common.is_hex_code(0x47))
  assert_false(@http_common.is_hex_code(0x67))
}

///|
test "ipv6_zone_and_ipvfuture_character_grammar" {
  assert_true(@http_common.is_valid_ipv6_zone("eth0"[:]))
  assert_true(@http_common.is_valid_ipv6_zone("en-0.1_~"[:]))
  assert_true(@http_common.is_valid_ipv6_zone("25eth0"[:]))
  assert_true(@http_common.is_valid_ipv6_zone("eth%30"[:]))
  assert_false(@http_common.is_valid_ipv6_zone(""[:]))
  assert_false(@http_common.is_valid_ipv6_zone("eth%"[:]))
  assert_false(@http_common.is_valid_ipv6_zone("eth%2"[:]))
  assert_false(@http_common.is_valid_ipv6_zone("eth%zz"[:]))
  assert_false(@http_common.is_valid_ipv6_zone("eth0:80"[:]))
  assert_false(@http_common.is_valid_ipv6_zone("eth 0"[:]))
  assert_true(@http_common.is_ipvfuture_literal("v1.a"[:]))
  assert_true(@http_common.is_ipvfuture_literal("V1f.a:b-._~!$&'()*+,;="[:]))
  assert_false(@http_common.is_ipvfuture_literal("v1."[:]))
  assert_false(@http_common.is_ipvfuture_literal("v.abc"[:]))
  assert_true(@http_common.is_ipvfuture_literal("v1a.abc"[:]))
  assert_false(@http_common.is_ipvfuture_literal("v1.a%b"[:]))
  assert_false(@http_common.is_ipvfuture_literal("v1.a/b"[:]))
  assert_true(@http_common.is_ipvfuture_char(0x61))
  assert_true(@http_common.is_ipvfuture_char(0x7E))
  assert_false(@http_common.is_ipvfuture_char(0x25))
  assert_false(@http_common.is_ipvfuture_char(0x2F))
  assert_false(@http_common.is_ipvfuture_char(0x20))
}

///|
test "reg_name_percent_encoding_validation" {
  assert_false(@http_common.has_invalid_reg_name_percent("example.com"[:]))
  assert_false(@http_common.has_invalid_reg_name_percent("exa%41mple"[:]))
  assert_false(@http_common.has_invalid_reg_name_percent("a%2fb"[:]))
  assert_false(@http_common.has_invalid_reg_name_percent("a%FFb"[:]))
  assert_true(@http_common.has_invalid_reg_name_percent("exa%"[:]))
  assert_true(@http_common.has_invalid_reg_name_percent("exa%2"[:]))
  assert_true(@http_common.has_invalid_reg_name_percent("exa%zz"[:]))
  assert_true(@http_common.has_invalid_reg_name_percent("exa%2G"[:]))
  assert_true(@http_common.has_invalid_reg_name_percent("a%%41"[:]))
}

///|
test "usable_content_length_boundaries" {
  assert_true(@http_common.is_usable_content_length("0"))
  assert_true(@http_common.is_usable_content_length("00"))
  assert_true(@http_common.is_usable_content_length("42"))
  assert_true(@http_common.is_usable_content_length(" 42 "))
  assert_true(@http_common.is_usable_content_length("\t42\n"))
  assert_true(@http_common.is_usable_content_length("9223372036854775807"))
  assert_true(@http_common.is_usable_content_length("00009223372036854775807"))
  assert_false(@http_common.is_usable_content_length(""))
  assert_false(@http_common.is_usable_content_length("   "))
  assert_false(@http_common.is_usable_content_length("+1"))
  assert_false(@http_common.is_usable_content_length("-0"))
  assert_false(@http_common.is_usable_content_length("1_0"))
  assert_false(@http_common.is_usable_content_length("0x10"))
  assert_false(@http_common.is_usable_content_length("1 2"))
  assert_false(@http_common.is_usable_content_length("9223372036854775808"))
  assert_false(@http_common.is_usable_content_length("99999999999999999999"))
  assert_false(@http_common.is_usable_content_length("5\n6"))
}
