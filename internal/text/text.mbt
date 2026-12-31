// UTF-8 encoding and UTF-16 sanitization shared by the SDK, propagators and
// OTLP encoders. User-supplied strings may contain unpaired surrogates;
// replacing them with U+FFFD lets every encoder keep producing valid UTF-8
// instead of aborting.

///|
fn is_high_surrogate(unit : Int32) -> Bool {
  unit >= 0xD800 && unit <= 0xDBFF
}

///|
fn is_low_surrogate(unit : Int32) -> Bool {
  unit >= 0xDC00 && unit <= 0xDFFF
}

///|
pub fn has_unpaired_surrogate(value : StringView) -> Bool {
  let len = value.length()
  let mut i = 0
  while i < len {
    let unit = value.unsafe_get(i).to_int()
    if is_high_surrogate(unit) {
      if i + 1 < len && is_low_surrogate(value.unsafe_get(i + 1).to_int()) {
        i = i + 2
        continue
      }
      return true
    }
    if is_low_surrogate(unit) {
      return true
    }
    i = i + 1
  }
  false
}

// Build a string in which every unpaired surrogate is replaced with U+FFFD
// while well-formed surrogate pairs and ordinary code units are preserved.

///|
fn replace_unpaired_surrogates(value : StringView) -> String {
  let len = value.length()
  let sb = StringBuilder(capacity=len)
  let mut i = 0
  while i < len {
    let unit = value.unsafe_get(i).to_int()
    if is_high_surrogate(unit) {
      if i + 1 < len {
        let next = value.unsafe_get(i + 1).to_int()
        if is_low_surrogate(next) {
          sb.write_char(unit.unsafe_to_char())
          sb.write_char(next.unsafe_to_char())
          i = i + 2
          continue
        }
      }
      sb.write_char((0xFFFD).unsafe_to_char())
    } else if is_low_surrogate(unit) {
      sb.write_char((0xFFFD).unsafe_to_char())
    } else {
      sb.write_char(unit.unsafe_to_char())
    }
    i = i + 1
  }
  sb.to_string()
}

///|
pub fn encode_utf8_lossy(value : StringView) -> Bytes {
  if !has_unpaired_surrogate(value) {
    return @utf8.encode(value)
  }
  @utf8.encode(replace_unpaired_surrogates(value))
}

// Replace unpaired UTF-16 surrogates with U+FFFD while preserving well-formed
// pairs and returning valid strings unchanged.

///|
pub fn sanitize_utf16_surrogates(value : String) -> String {
  if !has_unpaired_surrogate(value[:]) {
    return value
  }
  replace_unpaired_surrogates(value[:])
}
