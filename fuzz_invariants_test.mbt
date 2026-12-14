// Randomized invariant tests for the W3C propagators.
//
// The parsers must accept arbitrary input without failing, and every encoder
// must round-trip: the encoded form decodes back to the original text, the
// normalized forms are stable, and the propagators preserve the span
// identifiers.

///|
struct FuzzRng {
  state : Ref[Int64]
}

///|
fn FuzzRng::new(seed : Int64) -> FuzzRng {
  { state: Ref(seed), }
}

///|
fn FuzzRng::next(self : FuzzRng) -> Int64 {
  // xorshift64
  let mut x = self.state.val
  x = x ^ (x >> 12)
  x = x ^ (x << 25)
  x = x ^ (x >> 27)
  self.state.val = x
  x
}

///|
fn FuzzRng::below(self : FuzzRng, bound : Int32) -> Int32 {
  let value = self.next() & 0x7FFFFFFFFFFFFFFFL
  (value % bound.to_int64()).to_int()
}

// Fragments used to build random header values. They cover the characters
// that drive the parsers (separators, escapes, whitespace) as well as
// multi-byte text.

///|
let fuzz_fragments : Array[String] = [
  "a", "b", "z", "0", "9", "_", "-", ".", "*", "/", "@", "~", "!", "#", "$", "%",
  "%20", "%2C", "%3B", "%zz", "%", "=", ";", ",", " ", "\t", "\r", "\n", "\"", "\\",
  "}", "{", "[", "]", ":", "|", "<", ">", "?", "^", "`", "'", "(", ")", "+", "é",
  "🤣", "\u{7f}", "\u{0}",
]

// HTTP token characters, the only characters a baggage key may hold.

///|
let fuzz_token_fragments : Array[String] = [
  "a", "b", "z", "A", "Z", "0", "9", "_", "-", ".", "~", "!", "#", "$", "%", "&",
  "'", "*", "+", "^", "`", "|",
]

///|
fn random_text(rng : FuzzRng, max_fragments : Int32) -> String {
  let sb = StringBuilder()
  let count = rng.below(max_fragments + 1)
  let mut i = 0
  while i < count {
    let fragment = fuzz_fragments[rng.below(fuzz_fragments.length())]
    sb.write_view(fragment[:])
    i = i + 1
  }
  sb.to_string()
}

///|
fn random_token(rng : FuzzRng) -> String {
  let sb = StringBuilder()
  let count = 1 + rng.below(6)
  let mut i = 0
  while i < count {
    let fragment = fuzz_token_fragments[rng.below(fuzz_token_fragments.length())]
    sb.write_view(fragment[:])
    i = i + 1
  }
  sb.to_string()
}

///|
fn random_bytes(rng : FuzzRng, count : Int32) -> Array[Int32] {
  let bytes : Array[Int32] = Array(capacity=count)
  let mut i = 0
  while i < count {
    bytes.push(rng.below(256))
    i = i + 1
  }
  bytes
}

// Whether a character may appear literally in a baggage value.

///|
fn is_literal_value_char(c : Char) -> Bool {
  let code = c.to_int()
  code == 0x21 ||
  (code >= 0x23 && code <= 0x2B && code != 0x25) ||
  (code >= 0x2D && code <= 0x3A) ||
  (code >= 0x3C && code <= 0x5B) ||
  (code >= 0x5D && code <= 0x7E)
}

///|
fn is_hex_digit(c : Char) -> Bool {
  (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')
}

///|
test "fuzz_percent_encoding_round_trips" {
  let rng = FuzzRng::new(0x1234_5678_9ABC_DEF0L)
  let mut i = 0
  while i < 3000 {
    let text = random_text(rng, 10)
    let encoded = @propagation.percent_encode(text)
    // The reported length must match the encoded form.
    assert_eq(@propagation.percent_encoded_length(text), encoded.length())
    // The encoded form only holds literal value characters and `%XX` escapes.
    let mut j = 0
    while j < encoded.length() {
      let c = encoded[j].unsafe_to_char()
      if c == '%' {
        assert_true(j + 2 < encoded.length())
        assert_true(is_hex_digit(encoded[j + 1].unsafe_to_char()))
        assert_true(is_hex_digit(encoded[j + 2].unsafe_to_char()))
        j = j + 3
      } else {
        assert_true(is_literal_value_char(c))
        j = j + 1
      }
    }
    // Decoding the encoded form returns the original text.
    assert_eq(@propagation.percent_decode(encoded), Some(text))
    i = i + 1
  }
}

///|
test "fuzz_percent_decode_is_stable" {
  let rng = FuzzRng::new(0x0FED_CBA9_8765_4321L)
  let mut i = 0
  while i < 2000 {
    let text = random_text(rng, 8)
    match @propagation.percent_decode(text) {
      Some(decoded) => {
        // A decoded value may hold any character; re-encoding and decoding
        // it again returns the same text.
        let encoded = @propagation.percent_encode(decoded)
        assert_eq(@propagation.percent_decode(encoded), Some(decoded))
      }
      None => ()
    }
    i = i + 1
  }
}

///|
test "fuzz_baggage_round_trips" {
  let rng = FuzzRng::new(0x0BAD_C0DE_1234_5678L)
  let mut i = 0
  while i < 2000 {
    let key = random_token(rng)
    let value = random_text(rng, 6)
    let pairs : Array[(String, String)] = [(key, value)]
    let formatted = @propagation.format_baggage(pairs)
    assert_eq(@propagation.parse_baggage(formatted), pairs)
    i = i + 1
  }
}

///|
test "fuzz_baggage_entries_round_trip" {
  let rng = FuzzRng::new(0x5EED_1234_ABCD_0001L)
  let mut i = 0
  while i < 2000 {
    let key = random_token(rng)
    let value = random_text(rng, 6)
    let property_key = random_token(rng)
    let property_value = random_text(rng, 4)
    let entries : Array[@propagation.BaggageEntry] = [
      @propagation.BaggageEntry::new(key, value, properties=[
        (property_key, property_value),
      ]),
    ]
    let formatted = @propagation.format_baggage_entries(entries)
    assert_eq(@propagation.parse_baggage_entries(formatted), entries)
    i = i + 1
  }
}

///|
test "fuzz_baggage_parsers_accept_arbitrary_input" {
  let rng = FuzzRng::new(0xDEAD_BEEF_0000_0001L)
  let mut i = 0
  while i < 2000 {
    let text = random_text(rng, 12)
    let pairs = @propagation.parse_baggage(text)
    let entries = @propagation.parse_baggage_entries(text)
    // The plain parser keeps the properties out of the way, so both parsers
    // see the same members and keys.
    assert_eq(pairs.length(), entries.length())
    let mut j = 0
    while j < pairs.length() {
      assert_eq(pairs[j].0, entries[j].key)
      assert_eq(pairs[j].1, entries[j].value)
      j = j + 1
    }
    i = i + 1
  }
}

///|
test "fuzz_tracestate_normalization_is_stable" {
  let rng = FuzzRng::new(0x0C0FFEE_1234_5678L)
  let mut i = 0
  while i < 3000 {
    let text = random_text(rng, 12)
    match @propagation.parse_tracestate(text) {
      Some(normalized) =>
        // The normalized form is valid and does not change any more.
        assert_eq(@propagation.parse_tracestate(normalized), Some(normalized))
      None => ()
    }
    i = i + 1
  }
}

///|
test "fuzz_tracestate_first_class_parser_matches_header_parser" {
  let rng = FuzzRng::new(0x7AC3_57A7_E000_0001L)
  let mut i = 0
  while i < 3000 {
    let text = random_text(rng, 12)
    let normalized = @propagation.parse_tracestate(text)
    let parsed = @propagation.Tracestate::parse(text)
    match (normalized, parsed) {
      (Some(header), Some(state)) => assert_eq(state.to_header(), header)
      (None, None) => ()
      _ => abort("tracestate parsers disagree on validity")
    }
    i = i + 1
  }
}

///|
test "fuzz_traceparent_round_trips" {
  let rng = FuzzRng::new(0x1234_ABCD_5678_9F0FL)
  let mut i = 0
  while i < 1000 {
    let trace_id = random_bytes(rng, 16)
    let span_id = random_bytes(rng, 8)
    // All-zero identifiers are invalid and are never formatted.
    if @api.is_zero(trace_id) || @api.is_zero(span_id) {
      i = i + 1
      continue
    }
    let flags = rng.below(4)
    let sc = @moonotel.span_context(trace_id, span_id, flags)
    let header = @propagation.format_traceparent(sc)
    let parsed = @propagation.parse_traceparent(header).unwrap()
    assert_eq(parsed.trace_id_hex(), sc.trace_id_hex())
    assert_eq(parsed.span_id_hex(), sc.span_id_hex())
    assert_eq(parsed.trace_flags(), sc.trace_flags() & 0x03)
    i = i + 1
  }
}

///|
test "fuzz_traceparent_parser_accepts_arbitrary_input" {
  let rng = FuzzRng::new(0x0F0F_0F0F_0F0F_0F0FL)
  let mut i = 0
  while i < 3000 {
    let text = random_text(rng, 20)
    match @propagation.parse_traceparent(text) {
      Some(sc) => {
        // A parsed context is valid and its identifiers are not all zero.
        assert_true(sc.is_valid())
        assert_false(@api.is_zero(sc.trace_id()))
        assert_false(@api.is_zero(sc.span_id()))
        // Only the sampled and random bits survive the round-trip.
        assert_true(sc.trace_flags() >= 0 && sc.trace_flags() <= 3)
      }
      None => ()
    }
    i = i + 1
  }
}

///|
fn random_tracestate_key(rng : FuzzRng) -> String {
  let first_chars = "abcdefghijklmnopqrstuvwxyz0123456789"
  let tail_chars = "abcdefghijklmnopqrstuvwxyz0123456789_-*/@"
  let count = 1 + rng.below(300)
  let sb = StringBuilder(capacity=count)
  sb.write_char(
    first_chars.unsafe_get(rng.below(first_chars.length())).unsafe_to_char(),
  )
  let mut i = 1
  while i < count {
    sb.write_char(
      tail_chars.unsafe_get(rng.below(tail_chars.length())).unsafe_to_char(),
    )
    i = i + 1
  }
  sb.to_string()
}

///|
fn random_tracestate_value(rng : FuzzRng) -> String {
  let count = 1 + rng.below(300)
  let sb = StringBuilder(capacity=count)
  let mut i = 0
  while i < count {
    let code = 0x21 + rng.below(0x7E - 0x21 + 1)
    let c = if code == 0x2C {
      '.'
    } else if code == 0x3D {
      '~'
    } else {
      code.unsafe_to_char()
    }
    sb.write_char(c)
    i = i + 1
  }
  sb.to_string()
}

///|
test "fuzz_tracestate_mutations_keep_the_header_valid" {
  let rng = FuzzRng::new(0x7157_A7E5_0000_0001L)
  let mut round = 0
  while round < 400 {
    let mut state = @propagation.Tracestate::empty()
    let mut step = 0
    while step < 30 {
      let entries = state.entries()
      let key = if entries.length() > 0 && rng.below(2) == 0 {
        entries[rng.below(entries.length())].0
      } else {
        random_tracestate_key(rng)
      }
      let value = random_tracestate_value(rng)
      let original = state
      let before = original.entries()
      let operation = rng.below(3)
      state = if operation == 0 {
        state.add(key, value)
      } else if operation == 1 {
        state.update(key, value)
      } else {
        state.remove(key)
      }
      assert_eq(original.entries(), before)
      assert_true(state.length() <= @propagation.TRACESTATE_MAX_MEMBERS)
      let header = state.to_header()
      assert_true(header.length() <= @propagation.TRACESTATE_MAX_LENGTH)
      match @propagation.Tracestate::parse(header) {
        Some(parsed) => {
          assert_eq(parsed.length(), state.length())
          assert_eq(parsed.entries(), state.entries())
        }
        None => abort("mutated tracestate did not round-trip")
      }
      step = step + 1
    }
    round = round + 1
  }
}

///|
fn random_baggage_entries(
  rng : FuzzRng,
  count : Int32,
  max_value_fragments : Int32,
) -> Array[@propagation.BaggageEntry] {
  let entries : Array[@propagation.BaggageEntry] = []
  let mut i = 0
  while i < count {
    let properties : Array[(String, String)] = []
    let property_count = rng.below(3)
    let mut j = 0
    while j < property_count {
      properties.push((random_token(rng), random_text(rng, 4)))
      j = j + 1
    }
    entries.push(
      @propagation.BaggageEntry::new(
        random_token(rng),
        random_text(rng, max_value_fragments),
        properties~,
      ),
    )
    i = i + 1
  }
  entries
}

// Formatting a list of valid members must respect both W3C limits, and the
// members that fit must parse back to exactly the same prefix. Truncation is
// whole-member: a member that would exceed the byte budget and every following
// member are dropped, so the parsed list is always a prefix of the input.

///|
fn check_baggage_limit_round_trip(
  entries : Array[@propagation.BaggageEntry],
) -> Unit raise {
  let header = @propagation.format_baggage_entries(entries)
  assert_true(header.length() <= @propagation.BAGGAGE_MAX_BYTES)
  let parsed = @propagation.parse_baggage_entries(header)
  assert_true(parsed.length() <= @propagation.BAGGAGE_MAX_MEMBERS)
  assert_true(parsed.length() <= entries.length())
  let mut i = 0
  while i < parsed.length() {
    assert_eq(parsed[i], entries[i])
    i = i + 1
  }
  // Formatting is canonical: the output that fit re-encodes to itself, and
  // the plain parser sees the same members with properties dropped.
  assert_eq(@propagation.format_baggage_entries(parsed), header)
  let pairs = @propagation.parse_baggage(header)
  assert_eq(pairs.length(), parsed.length())
  let mut j = 0
  while j < pairs.length() {
    assert_eq(pairs[j], (parsed[j].key, parsed[j].value))
    j = j + 1
  }
}

///|
test "fuzz_baggage_member_limit_truncates_whole_members" {
  let rng = FuzzRng::new(0x0BAD_5EED_0000_0002L)
  let mut round = 0
  while round < 300 {
    let count = rng.below(90)
    let entries = random_baggage_entries(rng, count, 6)
    check_baggage_limit_round_trip(entries)
    round = round + 1
  }
}

///|
test "fuzz_baggage_byte_limit_truncates_whole_members" {
  let rng = FuzzRng::new(0x0BAD_5EED_0000_0003L)
  let mut round = 0
  while round < 300 {
    // Long values (and occasionally several properties) push the normalized
    // header past 8192 bytes after a small number of members.
    let count = 1 + rng.below(40)
    let entries = random_baggage_entries(rng, count, 400)
    check_baggage_limit_round_trip(entries)
    round = round + 1
  }
}

///|
test "fuzz_baggage_parse_format_round_trips" {
  let rng = FuzzRng::new(0x0BAD_5EED_0000_0004L)
  let mut i = 0
  while i < 3000 {
    let text = random_text(rng, 12)
    let entries = @propagation.parse_baggage_entries(text)
    let header = @propagation.format_baggage_entries(entries)
    let reparsed = @propagation.parse_baggage_entries(header)
    assert_eq(reparsed, entries)
    assert_eq(@propagation.format_baggage_entries(reparsed), header)
    let pairs = @propagation.parse_baggage(text)
    let pair_header = @propagation.format_baggage(pairs)
    let reparsed_pairs = @propagation.parse_baggage(pair_header)
    assert_eq(reparsed_pairs, pairs)
    assert_eq(@propagation.format_baggage(reparsed_pairs), pair_header)
    i = i + 1
  }
}

///|
test "fuzz_tracestate_parse_format_round_trips" {
  let rng = FuzzRng::new(0x0BAD_5EED_0000_0005L)
  let mut i = 0
  while i < 3000 {
    let text = random_text(rng, 12)
    match @propagation.Tracestate::parse(text) {
      Some(state) => {
        let header = state.to_header()
        match @propagation.Tracestate::parse(header) {
          Some(reparsed) => {
            assert_eq(reparsed.entries(), state.entries())
            assert_eq(reparsed.to_header(), header)
          }
          None => abort("normalized tracestate did not parse: " + header)
        }
      }
      None => ()
    }
    i = i + 1
  }
}
