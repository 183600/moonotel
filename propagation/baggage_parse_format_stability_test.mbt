///|
fn baggage_st_next(state : Ref[Int64]) -> Int64 {
  let mut x = state.val
  x = x ^ (x >> 12)
  x = x ^ (x << 25)
  x = x ^ (x >> 27)
  state.val = x
  x
}

///|
let baggage_st_fragments : Array[String] = [
  "a", "b", "Z", "0", "9", "!", "#", "$", "&", "'", "*", "+", "-", ".", "^", "_",
  "`", "|", "~", "=", ";", ",", " ", "\t", "%20", "%2C", "%3B", "%41", "%C3%A9",
  "%FF", "%", "%z", "é", "🤣", "\u{7f}", "\u{0}",
]

///|
fn baggage_st_string(state : Ref[Int64], max_len : Int32) -> String {
  let n = (baggage_st_next(state) & 0x7FFFFFFFFFFFFFFFL) %
    (max_len + 1).to_int64()
  let sb = StringBuilder()
  let mut i = 0
  while i < n.to_int() {
    let idx = ((baggage_st_next(state) & 0x7FFFFFFFFFFFFFFFL) %
    baggage_st_fragments.length().to_int64()).to_int()
    sb.write_string(baggage_st_fragments[idx])
    i = i + 1
  }
  sb.to_string()
}

///|
test "baggage_st_parse_format_stability" {
  let state : Ref[Int64] = Ref(0x5EED_1234_ABCD_0001L)
  let mut iteration = 0
  while iteration < 20000 {
    let input = baggage_st_string(state, 14)
    let entries = @propagation.parse_baggage_entries(input)
    let formatted = @propagation.format_baggage_entries(entries)
    let reparsed = @propagation.parse_baggage_entries(formatted)
    if reparsed != entries {
      abort("parse-format instability at iteration " + iteration.to_string())
    }
    let reformatted = @propagation.format_baggage_entries(reparsed)
    if reformatted != formatted {
      abort("format instability at iteration " + iteration.to_string())
    }
    iteration = iteration + 1
  }
}
