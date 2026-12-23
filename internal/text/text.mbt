// UTF-8 encoding and UTF-16 sanitization shared by the SDK, propagators and
// OTLP encoders. User-supplied strings may contain unpaired surrogates;
// replacing them with U+FFFD lets every encoder keep producing valid UTF-8
// instead of aborting.

///|
pub fn has_unpaired_surrogate(value : StringView) -> Bool {
  let len = value.length()
  let mut i = 0
  while i < len {
    let unit = value.unsafe_get(i).to_int()
    if unit >= 0xD800 && unit <= 0xDBFF {
      if i + 1 < len {
        let next = value.unsafe_get(i + 1).to_int()
        if next >= 0xDC00 && next <= 0xDFFF {
          i = i + 2
          continue
        }
      }
      return true
    } else if unit >= 0xDC00 && unit <= 0xDFFF {
      return true
    }
    i = i + 1
  }
  false
}

///|
pub fn encode_utf8_lossy(value : StringView) -> Bytes {
  if !has_unpaired_surrogate(value) {
    return @utf8.encode(value)
  }
  let len = value.length()
  let sb = StringBuilder()
  let mut j = 0
  while j < len {
    let unit = value.unsafe_get(j).to_int()
    if unit >= 0xD800 && unit <= 0xDBFF {
      if j + 1 < len {
        let next = value.unsafe_get(j + 1).to_int()
        if next >= 0xDC00 && next <= 0xDFFF {
          sb.write_char(unit.unsafe_to_char())
          sb.write_char(next.unsafe_to_char())
          j = j + 2
          continue
        }
      }
      sb.write_char((0xFFFD).unsafe_to_char())
    } else if unit >= 0xDC00 && unit <= 0xDFFF {
      sb.write_char((0xFFFD).unsafe_to_char())
    } else {
      sb.write_char(unit.unsafe_to_char())
    }
    j = j + 1
  }
  @utf8.encode(sb.to_string())
}

// Replace unpaired UTF-16 surrogates with U+FFFD while preserving well-formed
// pairs and returning valid strings unchanged.

///|
pub fn sanitize_utf16_surrogates(value : String) -> String {
  let len = value.length()
  let mut i = 0
  while i < len {
    let unit = value.unsafe_get(i).to_int()
    if unit >= 0xD800 && unit <= 0xDBFF {
      if i + 1 < len {
        let next = value.unsafe_get(i + 1).to_int()
        if next >= 0xDC00 && next <= 0xDFFF {
          i = i + 2
          continue
        }
      }
      break
    } else if unit >= 0xDC00 && unit <= 0xDFFF {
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
    let unit = value.unsafe_get(j).to_int()
    if unit >= 0xD800 && unit <= 0xDBFF {
      if j + 1 < len {
        let next = value.unsafe_get(j + 1).to_int()
        if next >= 0xDC00 && next <= 0xDFFF {
          sb.write_char(unit.unsafe_to_char())
          sb.write_char(next.unsafe_to_char())
          j = j + 2
          continue
        }
      }
      sb.write_char((0xFFFD).unsafe_to_char())
    } else if unit >= 0xDC00 && unit <= 0xDFFF {
      sb.write_char((0xFFFD).unsafe_to_char())
    } else {
      sb.write_char(unit.unsafe_to_char())
    }
    j = j + 1
  }
  sb.to_string()
}
