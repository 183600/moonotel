// Seed-based regression tests for the public `traceparent` contract: every
// accepted header must serialize back to a canonical, parseable version-00
// header with the same IDs and known flags. Structured near-valid inputs
// exercise the version, extension and duplicate-combining paths; arbitrary
// SpanContext IDs exercise the serializer fallback used for out-of-range
// elements.

///|
fn traceparent_probe_next(state : Ref[UInt64]) -> Int32 {
  let mut x = state.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  state.val = x
  (x % 1000000007UL).to_int()
}

///|
fn traceparent_append_hex(
  sb : StringBuilder,
  count : Int32,
  state : Ref[UInt64],
) -> Unit {
  let mut i = 0
  while i < count {
    let digit = traceparent_probe_next(state) % 16
    let code = if digit < 10 { 48 + digit } else { 87 + digit }
    sb.write_char(code.unsafe_to_char())
    i = i + 1
  }
}

///|
fn traceparent_append_char(
  sb : StringBuilder,
  alphabet : Array[Int32],
  state : Ref[UInt64],
) -> Unit {
  let index = traceparent_probe_next(state) % alphabet.length()
  sb.write_char(alphabet.unsafe_get(index).unsafe_to_char())
}

///|
fn assert_traceparent_round_trip(value : String) -> Unit raise {
  match @propagation.parse_traceparent(value) {
    Some(sc) => {
      assert_true(sc.is_valid())
      assert_true(sc.is_remote())
      assert_eq(sc.trace_id_view().length(), 16)
      assert_eq(sc.span_id_view().length(), 8)
      let formatted = @propagation.format_traceparent(sc)
      assert_eq(formatted.length(), 55)
      match @propagation.parse_traceparent(formatted) {
        Some(round) => {
          assert_true(round.is_valid())
          assert_true(round.is_remote())
          assert_eq(round.trace_id_hex(), sc.trace_id_hex())
          assert_eq(round.span_id_hex(), sc.span_id_hex())
          assert_eq(round.trace_flags(), sc.trace_flags())
        }
        None => abort("formatted traceparent did not parse: " + formatted)
      }
    }
    None => ()
  }
}

///|
test "traceparent structured fuzz round trip" {
  let state : Ref[UInt64] = Ref(0x243F6A8885A308D3UL)
  let versions : Array[String] = ["00", "01", "0a", "10", "ff", "0A"]
  let extension_alphabet : Array[Int32] = [
    0x30, 0x39, 0x61, 0x66, 0x41, 0x46, 0x2D, 0x2C, 0x20, 0x09, 0x25, 0x7A,
  ]
  let mut round = 0
  while round < 20000 {
    let sb = StringBuilder()
    if traceparent_probe_next(state) % 8 == 0 {
      sb.write_char(' ')
    }
    if traceparent_probe_next(state) % 8 == 0 {
      sb.write_char('\t')
    }
    let version_index = traceparent_probe_next(state) % versions.length()
    sb.write_string(versions.unsafe_get(version_index))
    sb.write_char('-')
    traceparent_append_hex(sb, 32, state)
    sb.write_char('-')
    traceparent_append_hex(sb, 16, state)
    sb.write_char('-')
    traceparent_append_hex(sb, 2, state)
    if traceparent_probe_next(state) % 2 == 0 {
      sb.write_char('-')
      let extension_length = traceparent_probe_next(state) % 13
      let mut i = 0
      while i < extension_length {
        traceparent_append_char(sb, extension_alphabet, state)
        i = i + 1
      }
      if traceparent_probe_next(state) % 3 == 0 {
        sb.write_string(", 00-")
        traceparent_append_hex(sb, 32, state)
        sb.write_char('-')
        traceparent_append_hex(sb, 16, state)
        sb.write_string("-01")
      }
    }
    if traceparent_probe_next(state) % 8 == 0 {
      sb.write_char(' ')
    }
    assert_traceparent_round_trip(sb.to_string())
    round = round + 1
  }
}

///|
test "traceparent serialized ids round trip fuzz" {
  let state : Ref[UInt64] = Ref(0x13198A2E03707344UL)
  let mut round = 0
  while round < 5000 {
    let trace_id = Array::make(16, 0)
    let span_id = Array::make(8, 0)
    let mut i = 0
    while i < 16 {
      trace_id[i] = traceparent_probe_next(state) % 768 - 256
      i = i + 1
    }
    i = 0
    while i < 8 {
      span_id[i] = traceparent_probe_next(state) % 768 - 256
      i = i + 1
    }
    // Keep both IDs nonzero after the serializer's low-nibble canonicalization.
    trace_id[0] = traceparent_probe_next(state) % 255 + 1
    span_id[0] = traceparent_probe_next(state) % 255 + 1
    let flags = traceparent_probe_next(state) - 500000000
    let sc = @api.span_context(trace_id, span_id, flags, is_remote=true)
    assert_true(sc.is_valid())
    let formatted = @propagation.format_traceparent(sc)
    assert_eq(formatted.length(), 55)
    match @propagation.parse_traceparent(formatted) {
      Some(round) => {
        assert_eq(round.trace_id_hex(), sc.trace_id_hex())
        assert_eq(round.span_id_hex(), sc.span_id_hex())
        assert_eq(round.trace_flags(), sc.trace_flags() & 3)
      }
      None => abort("formatted traceparent did not parse: " + formatted)
    }
    round = round + 1
  }
}
