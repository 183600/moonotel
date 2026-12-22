///|
test "JSON hex encoding matches bytes_to_hex for every length" {
  let mut len = 0
  while len <= 17 {
    let bytes : Array[Int32] = Array(capacity=len)
    let mut i = 0
    while i < len {
      bytes.push(
        if i % 7 == 0 {
          -1
        } else if i % 5 == 0 {
          256 + i
        } else {
          (i * 37 + 5) & 0xFF
        },
      )
      i = i + 1
    }
    let sb = JsonBuf::new(4)
    json_write_hex_quoted(sb, bytes)
    let actual = @utf8.decode_lossy(sb.to_bytes())
    assert_eq(actual, "\"" + @api.bytes_to_hex(bytes) + "\"")
    len = len + 1
  }
}

///|
test "JSON hex encoding renders out-of-range values in the scalar fallback" {
  let values : Array[Int32] = [
    256, 271, 272, 512, 4095, 65535, 65536, 2147483647, -1, -256, -2147483648,
  ]
  for value in values {
    let sb = JsonBuf::new(1)
    json_write_hex_quoted(sb, [value])
    let actual = @utf8.decode_lossy(sb.to_bytes())
    assert_eq(actual, "\"" + @api.bytes_to_hex([value]) + "\"")
  }
}
