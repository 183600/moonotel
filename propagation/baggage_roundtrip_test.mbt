///|
fn baggage_rt_next(state : Ref[Int64]) -> Int64 {
  let mut x = state.val
  x = x ^ (x >> 12)
  x = x ^ (x << 25)
  x = x ^ (x >> 27)
  state.val = x
  x
}

///|
fn baggage_rt_string(state : Ref[Int64], max_len : Int32) -> String {
  let n = (baggage_rt_next(state) & 0x7FFFFFFFFFFFFFFFL) %
    (max_len + 1).to_int64()
  let arr : Array[Char] = []
  let mut i = 0
  while i < n.to_int() {
    let v = baggage_rt_next(state) & 0xFFFFL
    arr.push(v.to_int().unsafe_to_char())
    i = i + 1
  }
  String::from_array(arr)
}

///|
fn baggage_rt_token(state : Ref[Int64]) -> String {
  let alphabet = "abcXYZ019!#$%&'*+-.^_`|~"
  let n = 1 + ((baggage_rt_next(state) & 0x7FFFFFFFFFFFFFFFL) % 5).to_int()
  let arr : Array[Char] = []
  let mut i = 0
  while i < n {
    let idx = ((baggage_rt_next(state) & 0x7FFFFFFFFFFFFFFFL) %
    alphabet.length().to_int64()).to_int()
    arr.push(alphabet[idx].unsafe_to_char())
    i = i + 1
  }
  String::from_array(arr)
}

///|
fn baggage_rt_sanitize(value : String) -> String {
  match @propagation.percent_decode(@propagation.percent_encode(value)) {
    Some(decoded) => decoded
    None => abort("sanitize failed")
  }
}

///|
test "baggage_rt_random_entries_roundtrip" {
  let state : Ref[Int64] = Ref(0x0BAD_C0DE_1234_5678L)
  let mut iteration = 0
  while iteration < 5000 {
    let entries : Array[@propagation.BaggageEntry] = []
    let expected : Array[@propagation.BaggageEntry] = []
    let member_count = 1 +
      ((baggage_rt_next(state) & 0x7FFFFFFFFFFFFFFFL) % 4).to_int()
    let mut m = 0
    while m < member_count {
      let key = baggage_rt_token(state) + m.to_string()
      let value = baggage_rt_string(state, 5)
      let properties : Array[(String, String)] = []
      let expected_properties : Array[(String, String)] = []
      let property_count = ((baggage_rt_next(state) & 0x7FFFFFFFFFFFFFFFL) % 3).to_int()
      let mut p = 0
      while p < property_count {
        let property_key = baggage_rt_token(state) + p.to_string()
        let property_value = baggage_rt_string(state, 3)
        properties.push((property_key, property_value))
        expected_properties.push(
          (property_key, baggage_rt_sanitize(property_value)),
        )
        p = p + 1
      }
      entries.push(@propagation.BaggageEntry::new(key, value, properties~))
      expected.push(
        @propagation.BaggageEntry::new(
          key,
          baggage_rt_sanitize(value),
          properties=expected_properties,
        ),
      )
      m = m + 1
    }
    let formatted = @propagation.format_baggage_entries(entries)
    let parsed = @propagation.parse_baggage_entries(formatted)
    if parsed != expected {
      abort("roundtrip mismatch at iteration " + iteration.to_string())
    }
    let reformatted = @propagation.format_baggage_entries(parsed)
    if reformatted != formatted {
      abort("format instability at iteration " + iteration.to_string())
    }
    iteration = iteration + 1
  }
}
