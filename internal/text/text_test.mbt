///|
test "unpaired_surrogate_detection" {
  let high = (0xD800).unsafe_to_char()
  let low = (0xDC00).unsafe_to_char()
  let pair = String::from_array([high, low])
  assert_false(@text.has_unpaired_surrogate(""[:]))
  assert_false(@text.has_unpaired_surrogate("plain ascii"[:]))
  assert_false(@text.has_unpaired_surrogate("café 😀"[:]))
  assert_false(@text.has_unpaired_surrogate(pair[:]))
  assert_true(@text.has_unpaired_surrogate(String::from_array([high])[:]))
  assert_true(@text.has_unpaired_surrogate(String::from_array([low])[:]))
  assert_true(
    @text.has_unpaired_surrogate(String::from_array([high, high, low])[:]),
  )
  assert_true(
    @text.has_unpaired_surrogate(String::from_array([low, high, low])[:]),
  )
  assert_true(
    @text.has_unpaired_surrogate(String::from_array([high, low, low])[:]),
  )
  assert_true(
    @text.has_unpaired_surrogate(String::from_array([high, low, high])[:]),
  )
}

///|
test "sanitize_utf16_surrogates_preserves_valid_text" {
  let high = (0xD800).unsafe_to_char()
  let low = (0xDC00).unsafe_to_char()
  let pair = String::from_array([high, low])
  assert_eq(
    @text.sanitize_utf16_surrogates("plain café 😀"),
    "plain café 😀",
  )
  assert_eq(@text.sanitize_utf16_surrogates(pair), pair)
  assert_eq(
    @text.sanitize_utf16_surrogates(String::from_array([high])),
    "\u{FFFD}",
  )
  assert_eq(
    @text.sanitize_utf16_surrogates(String::from_array([low])),
    "\u{FFFD}",
  )
  assert_eq(
    @text.sanitize_utf16_surrogates(String::from_array([high, high, low])),
    "\u{FFFD}" + pair,
  )
  assert_eq(
    @text.sanitize_utf16_surrogates(String::from_array([low, high, low])),
    "\u{FFFD}" + pair,
  )
  assert_eq(
    @text.sanitize_utf16_surrogates(String::from_array([high, low, low])),
    pair + "\u{FFFD}",
  )
  assert_eq(
    @text.sanitize_utf16_surrogates(String::from_array([high, low, high])),
    pair + "\u{FFFD}",
  )
}

///|
test "encode_utf8_lossy_outputs_valid_utf8_bytes" {
  let high = (0xD800).unsafe_to_char()
  let low = (0xDC00).unsafe_to_char()
  let lone_high = String::from_array([high])
  let lone_low = String::from_array([low])
  let pair = String::from_array([high, low])
  assert_eq(@text.encode_utf8_lossy(""[:]), b"")
  assert_eq(@text.encode_utf8_lossy("abc"[:]), b"abc")
  assert_eq(@text.encode_utf8_lossy("a😀b"[:]), b"a\xf0\x9f\x98\x80b")
  assert_eq(@text.encode_utf8_lossy(pair[:]), b"\xf0\x90\x80\x80")
  assert_eq(@text.encode_utf8_lossy(lone_high[:]), b"\xef\xbf\xbd")
  assert_eq(@text.encode_utf8_lossy(lone_low[:]), b"\xef\xbf\xbd")
  let high_then_pair = String::from_array([high, high, low])
  assert_eq(
    @text.encode_utf8_lossy(high_then_pair[:]),
    b"\xef\xbf\xbd\xf0\x90\x80\x80",
  )
  let pair_then_low = String::from_array([high, low, low])
  assert_eq(
    @text.encode_utf8_lossy(pair_then_low[:]),
    b"\xf0\x90\x80\x80\xef\xbf\xbd",
  )
}
