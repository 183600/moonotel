///|
fn baggage_pe_rng_next(state : Ref[Int64]) -> Int64 {
  let mut x = state.val
  x = x ^ (x >> 12)
  x = x ^ (x << 25)
  x = x ^ (x >> 27)
  state.val = x
  x
}

///|
fn baggage_pe_random_string(state : Ref[Int64], max_len : Int32) -> String {
  let n = (baggage_pe_rng_next(state) & 0x7FFFFFFFFFFFFFFFL) %
    (max_len + 1).to_int64()
  let arr : Array[Char] = []
  let mut i = 0
  while i < n.to_int() {
    let v = baggage_pe_rng_next(state) & 0xFFFFL
    arr.push(v.to_int().unsafe_to_char())
    i = i + 1
  }
  String::from_array(arr)
}

///|
test "baggage_pe_valid_pair_plus_lone_surrogate" {
  let arr : Array[Char] = []
  arr.push((0xD83D).unsafe_to_char())
  arr.push((0xDE00).unsafe_to_char())
  arr.push((0xD800).unsafe_to_char())
  let s = String::from_array(arr)
  let encoded = @propagation.percent_encode(s)
  if encoded != "%F0%9F%98%80%EF%BF%BD" {
    abort("surrogate pair encoding mismatch: " + encoded)
  }
  let arr2 : Array[Char] = []
  arr2.push((0xD800).unsafe_to_char())
  arr2.push((0xD83D).unsafe_to_char())
  arr2.push((0xDE00).unsafe_to_char())
  let s2 = String::from_array(arr2)
  let encoded2 = @propagation.percent_encode(s2)
  if encoded2 != "%EF%BF%BD%F0%9F%98%80" {
    abort("leading lone surrogate encoding mismatch: " + encoded2)
  }
}

///|
test "baggage_pe_single_code_unit_lengths" {
  let mut code = 0
  while code <= 0xFFFF {
    let s = String::from_array([code.unsafe_to_char()])
    let encoded = @propagation.percent_encode(s)
    if @propagation.percent_encoded_length(s) != encoded.length() {
      abort(
        "length mismatch at " +
        code.to_string() +
        ": " +
        @propagation.percent_encoded_length(s).to_string() +
        " vs " +
        encoded.length().to_string(),
      )
    }
    code = code + 1
  }
}

///|
test "baggage_pe_random_strings_lengths" {
  let state : Ref[Int64] = Ref(0x1234_5678_9ABC_DEF0L)
  let mut i = 0
  while i < 20000 {
    let s = baggage_pe_random_string(state, 12)
    let encoded = @propagation.percent_encode(s)
    if @propagation.percent_encoded_length(s) != encoded.length() {
      abort("length mismatch on random string iteration " + i.to_string())
    }
    match @propagation.percent_decode(encoded) {
      Some(decoded) => {
        let reencoded = @propagation.percent_encode(decoded)
        if reencoded != encoded {
          abort("reencode mismatch on random string iteration " + i.to_string())
        }
      }
      None =>
        abort(
          "decode of encoded failed on random string iteration " + i.to_string(),
        )
    }
    i = i + 1
  }
}
