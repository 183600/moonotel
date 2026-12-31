// Parse an environment value as a non-negative decimal integer. The standard
// OTEL environment variables use decimal notation, so `parse_int`'s support
// for hexadecimal, octal, binary and digit separators must not leak through.

///|
fn is_ascii_digit(code : Int32) -> Bool {
  code >= 0x30 && code <= 0x39
}

///|
fn parse_decimal_int(value : StringView) -> Int32? {
  let len = value.length()
  if len == 0 {
    return None
  }
  let mut number = 0
  let mut i = 0
  while i < len {
    let code = value.unsafe_get(i).to_int()
    if !is_ascii_digit(code) {
      return None
    }
    let digit = code - 0x30
    if number > (2147483647 - digit) / 10 {
      return None
    }
    number = number * 10 + digit
    i = i + 1
  }
  Some(number)
}

// Read a non-negative decimal integer from the environment variable `name`.
// An absent, blank, malformed or negative value yields `None`; surrounding
// whitespace is ignored.

///|
fn parse_env_non_negative_int(name : String) -> Int32? {
  match @env.get_env_var(name) {
    Some(value) => {
      let trimmed = value.trim()
      if trimmed == "" {
        None
      } else {
        parse_decimal_int(trimmed)
      }
    }
    None => None
  }
}

// Read a non-negative decimal integer from the environment variable `name`,
// falling back to `default` when the variable is absent, blank, malformed or
// negative.

///|
fn env_non_negative_int(name : String, default : Int32) -> Int32 {
  match parse_env_non_negative_int(name) {
    Some(value) => value
    None => default
  }
}

// Check the decimal floating-point grammar used by the standard OTEL
// environment variables: an optional sign, a digit run with an optional
// fractional part, and an optional decimal exponent. Other forms accepted by
// `parse_double` (digit separators, hexadecimal floats, infinities and NaN)
// are not part of that notation.

///|
fn is_decimal_float(value : StringView) -> Bool {
  let len = value.length()
  if len == 0 {
    return false
  }
  let mut i = 0
  let first = value.unsafe_get(i).to_int()
  if first == 0x2B || first == 0x2D {
    i = i + 1
  }
  let mut digits = 0
  while i < len {
    let code = value.unsafe_get(i).to_int()
    if !is_ascii_digit(code) {
      break
    }
    digits = digits + 1
    i = i + 1
  }
  if i < len && value.unsafe_get(i) == '.' {
    i = i + 1
    while i < len {
      let code = value.unsafe_get(i).to_int()
      if !is_ascii_digit(code) {
        break
      }
      digits = digits + 1
      i = i + 1
    }
  }
  if digits == 0 {
    return false
  }
  if i < len {
    let code = value.unsafe_get(i).to_int()
    if code != 0x45 && code != 0x65 {
      return false
    }
    i = i + 1
    if i < len {
      let sign = value.unsafe_get(i).to_int()
      if sign == 0x2B || sign == 0x2D {
        i = i + 1
      }
    }
    let mut exponent_digits = 0
    while i < len {
      let code = value.unsafe_get(i).to_int()
      if !is_ascii_digit(code) {
        return false
      }
      exponent_digits = exponent_digits + 1
      i = i + 1
    }
    if exponent_digits == 0 {
      return false
    }
  }
  true
}

///|
fn parse_decimal_double(value : StringView) -> Double? {
  if !is_decimal_float(value) {
    return None
  }
  let parsed = @string.parse_double(value) catch { _ => return None }
  Some(parsed)
}
