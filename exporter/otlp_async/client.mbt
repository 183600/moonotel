// OTLP/HTTP exporter backed by the real `moonbitlang/async/http` client.
//
// This is the production transport counterpart of the injectable `Transport`
// used by `@otlp.OtlpHttpExporter`: it POSTs an encoded
// `ExportTraceServiceRequest` to `<endpoint>/v1/traces`, with
// `Content-Type: application/x-protobuf` (`http/protobuf`) or
// `application/json` (`http/json`), decodes the response (including
// `partial_success`) and retries only retryable HTTP statuses. The
// `config.timeout_millis` budget covers the whole export: every attempt and
// every wait between retries is bounded by the remaining time, so retries
// cannot extend the configured deadline.
//
// The package targets native and wasm, which are the targets the async HTTP
// stack supports.

///|
fn is_success_status(status_code : Int32) -> Bool {
  status_code >= 200 && status_code <= 299
}

///|
fn is_retryable_status(status_code : Int32) -> Bool {
  match status_code {
    // OTLP/HTTP defines 408, 429, 502, 503 and 504 as retryable and requires
    // every other 4xx/5xx response to be treated as permanent.
    408 | 429 | 502 | 503 | 504 => true
    _ => false
  }
}

// Smallest power-of-two map capacity that holds `entries` entries without a
// rehash, accounting for the map's 13/16 grow threshold.

///|
fn map_capacity_for_entries(entries : Int32) -> Int32 {
  let capacity = entries.next_power_of_two()
  if entries > capacity * 13 / 16 {
    capacity * 2
  } else {
    capacity
  }
}

// Compression names are matched case-insensitively, like every other
// OTEL_EXPORTER_OTLP_* enum value.

///|
fn is_gzip_compression(compression : String) -> Bool {
  @otlp.normalize_enum(compression) == "gzip"
}

// Headers owned by the HTTP client's body framing and response decompression.
// Forwarding a configured value for one of them would contradict the request
// the client actually writes.

///|
fn is_transport_managed_header(lower : String) -> Bool {
  match lower {
    "content-length" | "transfer-encoding" | "accept-encoding" => true
    _ => false
  }
}

///|
fn request_headers(
  config : @otlp.OtlpHttpConfig,
  gzip : Bool,
) -> Map[@http.CaseInsensitiveString, String] {
  let headers = Map(
    [],
    capacity=map_capacity_for_entries(config.headers.length() + 4),
  )
  // Install the default `User-Agent` first: a configured one below replaces
  // it case-insensitively.
  headers.set(
    @http.CaseInsensitiveString("user-agent"),
    @otlp.default_user_agent(),
  )
  for key, value in config.headers {
    // A config assembled directly from the public fields has not passed
    // through the constructor, so validate again before forwarding a header
    // to the HTTP client. CR/LF in a value would otherwise split the request.
    if @otlp.is_valid_http_header_name(key) &&
      @otlp.is_valid_http_header_value(value) {
      // A configured `Content-Length` or `Transfer-Encoding` could contradict
      // the bytes actually written and make the collector wait for a body that
      // never arrives (or read past this request). A configured
      // `Accept-Encoding` would disable the client's automatic gzip response
      // decompression, while the OTLP response decoder still expects the
      // decoded bytes. Never forward those transport-managed fields.
      if !is_transport_managed_header(key.to_lower()) {
        headers.set(@http.CaseInsensitiveString(key), value)
      }
    }
  }
  // `Content-Encoding` must describe the body this exporter actually sends.
  // Drop any configured spelling, then add `gzip` below when the body is
  // compressed.
  headers.remove(@http.CaseInsensitiveString("content-encoding"))
  let content_type = @otlp.content_type_for_protocol(config.protocol)
  headers.set(@http.CaseInsensitiveString("content-type"), content_type)
  // The OTLP/HTTP specification asks the client to announce the response
  // format it accepts; the collector answers with the same format.
  headers.set(@http.CaseInsensitiveString("accept"), content_type)
  if gzip {
    headers.set(@http.CaseInsensitiveString("content-encoding"), "gzip")
  }
  headers
}

// Compress `data` with gzip. The encoder writes into an in-memory pipe that
// the returned reader drains.

///|
async fn gzip_compress(data : Bytes) -> Bytes {
  let reader = @io.MemoryReader() <| w => {
    let encoder = @gzip.Encoder(w)
    encoder.write(data)
    encoder.end()
  }
  defer reader.close()
  reader.read_all().binary()
}

// Parse two ASCII digits at `at` into their 0-99 value.

///|
fn http_date_two_digits(value : StringView, at : Int32) -> Int32? {
  let hi = value.unsafe_get(at).to_int()
  let lo = value.unsafe_get(at + 1).to_int()
  if hi < 0x30 || hi > 0x39 || lo < 0x30 || lo > 0x39 {
    return None
  }
  Some((hi - 0x30) * 10 + (lo - 0x30))
}

// Parse the four ASCII digits at `at` into their 0-9999 value.

///|
fn http_date_four_digits(value : StringView, at : Int32) -> Int32? {
  let high = match http_date_two_digits(value, at) {
    Some(value) => value
    None => return None
  }
  let low = match http_date_two_digits(value, at + 2) {
    Some(value) => value
    None => return None
  }
  Some(high * 100 + low)
}

// Number of the month named by a three-letter abbreviation, or `None`.

///|
fn http_date_month(name : StringView) -> Int32? {
  if name == "Jan" {
    Some(1)
  } else if name == "Feb" {
    Some(2)
  } else if name == "Mar" {
    Some(3)
  } else if name == "Apr" {
    Some(4)
  } else if name == "May" {
    Some(5)
  } else if name == "Jun" {
    Some(6)
  } else if name == "Jul" {
    Some(7)
  } else if name == "Aug" {
    Some(8)
  } else if name == "Sep" {
    Some(9)
  } else if name == "Oct" {
    Some(10)
  } else if name == "Nov" {
    Some(11)
  } else if name == "Dec" {
    Some(12)
  } else {
    None
  }
}

// Number of days since the Unix epoch of a proleptic Gregorian date, using
// Howard Hinnant's `days_from_civil` algorithm.

///|
fn days_from_civil(year : Int32, month : Int32, day : Int32) -> Int64 {
  let y = if month <= 2 { year - 1 } else { year }
  let era = if y >= 0 { y / 400 } else { (y - 399) / 400 }
  let yoe = y - era * 400
  let mp = (month + 9) % 12
  let doy = (153 * mp + 2) / 5 + day - 1
  let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
  (era * 146097 + doe - 719468).to_int64()
}

// Number of days of a proleptic Gregorian month, honoring the leap-year
// rules (divisible by 4, except centuries not divisible by 400).

///|
fn days_in_month(year : Int32, month : Int32) -> Int32 {
  match month {
    2 =>
      if year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) {
        29
      } else {
        28
      }
    4 | 6 | 9 | 11 => 30
    _ => 31
  }
}

// Whether the three-letter weekday abbreviation at `name` is a valid day name.

///|
fn is_short_weekday(name : StringView) -> Bool {
  name == "Mon" ||
  name == "Tue" ||
  name == "Wed" ||
  name == "Thu" ||
  name == "Fri" ||
  name == "Sat" ||
  name == "Sun"
}

// Whether `name` is a full English weekday name (the form used by the obsolete
// RFC 850 HTTP-date format).

///|
fn is_full_weekday(name : StringView) -> Bool {
  name == "Monday" ||
  name == "Tuesday" ||
  name == "Wednesday" ||
  name == "Thursday" ||
  name == "Friday" ||
  name == "Saturday" ||
  name == "Sunday"
}

// Year of a count of days since the Unix epoch, using Howard Hinnant's
// `civil_from_days` algorithm (the inverse of `days_from_civil`).

///|
fn civil_date_from_days(days : Int64) -> (Int32, Int32, Int32) {
  let z = days + 719468L
  let era = if z >= 0L { z / 146097L } else { (z - 146096L) / 146097L }
  let doe = z - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let y = yoe + era * 400L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let day = doy - (153L * mp + 2L) / 5L + 1L
  let month = if mp < 10L { mp + 3L } else { mp - 9L }
  let year = if month <= 2L { y + 1L } else { y }
  (year.to_int(), month.to_int(), day.to_int())
}

// The current UTC date and time, used to compare an RFC 850 timestamp against
// the RFC 9110 50-year window.

///|
fn current_utc_datetime() -> (Int32, Int32, Int32, Int32, Int32, Int32) {
  let now_seconds = (@env.now() / 1000).reinterpret_as_int64()
  let days = now_seconds / 86400L
  let seconds_of_day = (now_seconds % 86400L).to_int()
  let (year, month, day) = civil_date_from_days(days)
  (
    year,
    month,
    day,
    seconds_of_day / 3600,
    seconds_of_day / 60 % 60,
    seconds_of_day % 60,
  )
}

// The current UTC year, used to expand an RFC 850 two-digit year.

///|
fn current_utc_year() -> Int32 {
  current_utc_datetime().0
}

// Expand an RFC 850 two-digit year following the RFC 9110 rule: a timestamp
// that appears to be more than 50 years in the future represents the most
// recent past year with the same last two digits. The comparison uses whole
// years, so a year exactly 50 years ahead is still treated as future.

///|
fn expand_two_digit_year(year_pair : Int32, current_year : Int32) -> Int32 {
  let century = current_year - current_year % 100
  let candidate = century + year_pair
  // Choose the unique year with these last two digits inside the RFC 9110
  // 100-year window. The current-century candidate can be more than 50 years
  // in the past (for example `00` when the current year is 2051), in which
  // case the equivalent year in the next century is the closest one.
  if candidate < current_year - 50 {
    candidate + 100
  } else if candidate > current_year + 50 {
    candidate - 100
  } else {
    candidate
  }
}

// Whether a validated timestamp in `year` appears to be more than 50 years in
// the future. RFC 9110 compares the whole timestamp, not just its year, so a
// date in exactly `current_year + 50` can still be more than 50 years ahead.

///|
fn is_more_than_fifty_years_future(
  year : Int32,
  month : Int32,
  day : Int32,
  hour : Int32,
  minute : Int32,
  second : Int32,
) -> Bool {
  let (now_year, now_month, now_day, now_hour, now_minute, now_second) = current_utc_datetime()
  let cutoff_year = now_year + 50
  if year > cutoff_year {
    return true
  }
  if year < cutoff_year {
    return false
  }
  if month != now_month {
    return month > now_month
  }
  if day != now_day {
    return day > now_day
  }
  if hour != now_hour {
    return hour > now_hour
  }
  if minute != now_minute {
    return minute > now_minute
  }
  second > now_second
}

// Convert validated civil date/time fields to seconds since the Unix epoch.
// `second` may be 60 for a leap second, as allowed by HTTP-date.

///|
fn civil_time_seconds(
  year : Int32,
  month : Int32,
  day : Int32,
  hour : Int32,
  minute : Int32,
  second : Int32,
) -> Int64? {
  if year < 0 ||
    year > 9999 ||
    month < 1 ||
    month > 12 ||
    day < 1 ||
    day > days_in_month(year, month) ||
    hour < 0 ||
    hour > 23 ||
    minute < 0 ||
    minute > 59 ||
    second < 0 ||
    second > 60 {
    return None
  }
  let days = days_from_civil(year, month, day)
  Some(days * 86400L + (hour * 3600 + minute * 60 + second).to_int64())
}

// Parse the IMF-fixdate form of an HTTP date
// (`Sun, 06 Nov 1994 08:49:37 GMT`) into seconds since the Unix epoch.

///|
fn parse_imf_fixdate_seconds(value : StringView) -> Int64? {
  // `Www, dd Mmm yyyy HH:MM:SS GMT` is exactly 29 characters.
  if value.length() != 29 {
    return None
  }
  if !is_short_weekday(value.clamped_view(start=0, end=3)) ||
    value.unsafe_get(3).to_int() != 0x2C ||
    value.unsafe_get(4).to_int() != 0x20 ||
    value.unsafe_get(7).to_int() != 0x20 ||
    value.unsafe_get(11).to_int() != 0x20 ||
    value.unsafe_get(16).to_int() != 0x20 ||
    value.unsafe_get(19).to_int() != 0x3A ||
    value.unsafe_get(22).to_int() != 0x3A ||
    value.unsafe_get(25).to_int() != 0x20 ||
    value.unsafe_get(26).unsafe_to_char() != 'G' ||
    value.unsafe_get(27).unsafe_to_char() != 'M' ||
    value.unsafe_get(28).unsafe_to_char() != 'T' {
    return None
  }
  let day = match http_date_two_digits(value, 5) {
    Some(value) => value
    None => return None
  }
  let month = match http_date_month(value.clamped_view(start=8, end=11)) {
    Some(value) => value
    None => return None
  }
  let year = match http_date_four_digits(value, 12) {
    Some(value) => value
    None => return None
  }
  let hour = match http_date_two_digits(value, 17) {
    Some(value) => value
    None => return None
  }
  let minute = match http_date_two_digits(value, 20) {
    Some(value) => value
    None => return None
  }
  let second = match http_date_two_digits(value, 23) {
    Some(value) => value
    None => return None
  }
  civil_time_seconds(year, month, day, hour, minute, second)
}

// Parse the obsolete RFC 850 HTTP-date form
// (`Sunday, 06-Nov-94 08:49:37 GMT`) into seconds since the Unix epoch. The
// two-digit year is expanded relative to the current UTC year using the RFC
// 9110 "more than 50 years in the future" rule. Both full and abbreviated
// weekday names are accepted.

///|
fn parse_rfc850_date_seconds(value : StringView) -> Int64? {
  let comma = match value.find(",") {
    Some(index) => index
    None => return None
  }
  // RFC 850 requires exactly `", "` between the weekday and the date.
  if comma + 1 >= value.length() || value.unsafe_get(comma + 1).to_int() != 0x20 {
    return None
  }
  if !is_full_weekday(value.clamped_view(start=0, end=comma)) &&
    !is_short_weekday(value.clamped_view(start=0, end=comma)) {
    return None
  }
  // `", "` + `dd-Mmm-yy HH:MM:SS GMT` is 24 characters.
  let start = comma + 2
  if value.length() != start + 22 {
    return None
  }
  if value.unsafe_get(start + 2).to_int() != 0x2D ||
    value.unsafe_get(start + 6).to_int() != 0x2D ||
    value.unsafe_get(start + 9).to_int() != 0x20 ||
    value.unsafe_get(start + 12).to_int() != 0x3A ||
    value.unsafe_get(start + 15).to_int() != 0x3A ||
    value.unsafe_get(start + 18).to_int() != 0x20 ||
    value.unsafe_get(start + 19).unsafe_to_char() != 'G' ||
    value.unsafe_get(start + 20).unsafe_to_char() != 'M' ||
    value.unsafe_get(start + 21).unsafe_to_char() != 'T' {
    return None
  }
  let day = match http_date_two_digits(value, start) {
    Some(value) => value
    None => return None
  }
  let month = match
    http_date_month(value.clamped_view(start=start + 3, end=start + 6)) {
    Some(value) => value
    None => return None
  }
  let year_pair = match http_date_two_digits(value, start + 7) {
    Some(value) => value
    None => return None
  }
  let mut year = expand_two_digit_year(year_pair, current_utc_year())
  let hour = match http_date_two_digits(value, start + 10) {
    Some(value) => value
    None => return None
  }
  let minute = match http_date_two_digits(value, start + 13) {
    Some(value) => value
    None => return None
  }
  let second = match http_date_two_digits(value, start + 16) {
    Some(value) => value
    None => return None
  }
  // The year-only expansion keeps a candidate exactly 50 years ahead. RFC 9110
  // asks whether the full timestamp is more than 50 years in the future, so a
  // later date in that same year represents the most recent past year instead.
  if is_more_than_fifty_years_future(year, month, day, hour, minute, second) {
    year = year - 100
  }
  civil_time_seconds(year, month, day, hour, minute, second)
}

// Parse the obsolete asctime HTTP-date form (`Sun Nov  6 08:49:37 1994`) into
// seconds since the Unix epoch. The day is space-padded to two characters.

///|
fn parse_asctime_date_seconds(value : StringView) -> Int64? {
  // `Www Mmm dd HH:MM:SS yyyy` is exactly 24 characters.
  if value.length() != 24 {
    return None
  }
  if !is_short_weekday(value.clamped_view(start=0, end=3)) ||
    value.unsafe_get(3).to_int() != 0x20 ||
    value.unsafe_get(7).to_int() != 0x20 ||
    value.unsafe_get(10).to_int() != 0x20 ||
    value.unsafe_get(13).to_int() != 0x3A ||
    value.unsafe_get(16).to_int() != 0x3A ||
    value.unsafe_get(19).to_int() != 0x20 {
    return None
  }
  let month = match http_date_month(value.clamped_view(start=4, end=7)) {
    Some(value) => value
    None => return None
  }
  let day = if value.unsafe_get(8).to_int() == 0x20 {
    let digit = value.unsafe_get(9).to_int()
    if digit < 0x30 || digit > 0x39 {
      return None
    }
    digit - 0x30
  } else {
    match http_date_two_digits(value, 8) {
      Some(value) => value
      None => return None
    }
  }
  let hour = match http_date_two_digits(value, 11) {
    Some(value) => value
    None => return None
  }
  let minute = match http_date_two_digits(value, 14) {
    Some(value) => value
    None => return None
  }
  let second = match http_date_two_digits(value, 17) {
    Some(value) => value
    None => return None
  }
  let year = match http_date_four_digits(value, 20) {
    Some(value) => value
    None => return None
  }
  civil_time_seconds(year, month, day, hour, minute, second)
}

// Parse an IMF-fixdate HTTP-date into seconds since the Unix epoch. This is
// the format generated by senders per RFC 9110; the obsolete formats are
// handled by `parse_retry_after_date_seconds` for `Retry-After`.

///|
fn parse_http_date_seconds(value : StringView) -> Int64? {
  parse_imf_fixdate_seconds(value)
}

// Parse an HTTP-date accepted by RFC 9110 recipients into seconds since the
// Unix epoch: IMF-fixdate plus the obsolete RFC 850 and asctime forms. Any
// other value yields `None`.

///|
fn parse_retry_after_date_seconds(value : StringView) -> Int64? {
  // The formats overlap in length: a valid RFC 850 date with the full weekday
  // name "Tuesday" is also 29 bytes long. Try every format instead of
  // dispatching on the length alone.
  match parse_http_date_seconds(value) {
    Some(seconds) => Some(seconds)
    None =>
      match parse_rfc850_date_seconds(value) {
        Some(seconds) => Some(seconds)
        None => parse_asctime_date_seconds(value)
      }
  }
}

// Parse the delta-seconds form of an HTTP `Retry-After` header value. The
// result is capped at 60 seconds. Other forms yield `None` so that the caller
// can try the HTTP-date forms.

///|
fn parse_retry_after_seconds(value : StringView) -> Int32? {
  let len = value.length()
  if len == 0 {
    return None
  }
  let mut seconds = 0
  let mut i = 0
  while i < len {
    let code = value.unsafe_get(i).to_int()
    if code < 0x30 || code > 0x39 {
      return None
    }
    if seconds <= 60 {
      seconds = seconds * 10 + (code - 0x30)
      if seconds > 60 {
        seconds = 60
      }
    }
    i = i + 1
  }
  Some(seconds)
}

// Parse an HTTP `Retry-After` header value: delta-seconds or an HTTP-date
// (IMF-fixdate, or the obsolete RFC 850 / asctime forms that RFC 9110 requires
// recipients to accept). Returns the delay in milliseconds, capped at 60
// seconds so that a misbehaving server cannot stall the exporter indefinitely.
// Dates in the past yield a zero delay; other values yield `None`.

///|
fn retry_after_millis(value : String) -> Int32? {
  let trimmed = value.trim()
  if trimmed == "" {
    return None
  }
  match parse_retry_after_seconds(trimmed) {
    Some(seconds) => Some(seconds * 1000)
    None =>
      // Not a delta-seconds value: many servers send an HTTP-date instead,
      // occasionally in one of the obsolete formats RFC 9110 still requires
      // recipients to accept.
      match parse_retry_after_date_seconds(trimmed[:]) {
        Some(epoch_seconds) => {
          let now_seconds = (@env.now() / 1000).reinterpret_as_int64()
          let delay_seconds = epoch_seconds - now_seconds
          if delay_seconds <= 0 {
            Some(0)
          } else if delay_seconds > 60 {
            Some(60000)
          } else {
            Some((delay_seconds * 1000).to_int())
          }
        }
        None => None
      }
  }
}

// Base delay of the exponential retry backoff, in milliseconds.

///|
const RETRY_BASE_DELAY_MILLIS : Int32 = 100

// Upper bound of the fallback retry delay, in milliseconds. A cap keeps a
// server that stays unavailable from stalling shutdown for an unbounded time.

///|
const RETRY_MAX_DELAY_MILLIS : Int32 = 5000

// Milliseconds left before an overall export deadline. The result is clamped
// to zero once the deadline has passed and to the `Int32` range accepted by
// `@async.with_timeout` if the wall clock jumps backwards.

///|
fn remaining_timeout_millis(deadline : UInt64) -> Int32 {
  let now = @env.now()
  if now >= deadline {
    0
  } else {
    let remaining = deadline - now
    if remaining > 2147483647UL {
      2147483647
    } else {
      remaining.to_int()
    }
  }
}

// Failure reported when the overall export timeout expires between attempts
// (or before an attempt can start). The last attempt error, when there is one,
// is kept so the caller can see whether the budget was consumed by a timeout
// or by a retryable HTTP response.

///|
fn export_timeout_failure(last_failure : String) -> @sdk.ExportResult {
  if last_failure == "" {
    @sdk.ExportFailure("OTLP export timed out")
  } else {
    @sdk.ExportFailure(
      "OTLP export timed out (last error: " + last_failure + ")",
    )
  }
}

// Establish the overall export deadline. Encoding, compression, every request
// attempt and every retry wait share this one budget.

///|
fn export_deadline(config : @otlp.OtlpHttpConfig) -> UInt64? {
  let timeout = config.effective_timeout_millis()
  if timeout > 0 {
    Some(@env.now() + timeout.to_uint64())
  } else {
    None
  }
}

// Delay before retry `attempt` (1-based) when the server did not send a
// `Retry-After` header. The OTLP exporter specification requires an
// exponential backoff with jitter, so the delay doubles from 100ms up to a 5s
// cap. The deterministic +/-20% jitter avoids a synchronized retry wave from
// many exporters while keeping tests reproducible.

///|
fn retry_backoff_millis(attempt : Int32) -> Int32 {
  let attempt = if attempt < 1 { 1 } else { attempt }
  let mut base = RETRY_BASE_DELAY_MILLIS
  let mut exponent = 1
  while exponent < attempt && base < RETRY_MAX_DELAY_MILLIS {
    base = base * 2
    if base > RETRY_MAX_DELAY_MILLIS {
      base = RETRY_MAX_DELAY_MILLIS
    }
    exponent = exponent + 1
  }
  // Clamp the jitter input as well: a very large retry count must not overflow
  // the multiplication used to derive the deterministic jitter.
  let jitter_attempt = if attempt > 1000 { 1000 } else { attempt }
  let jitter_percent = jitter_attempt * 37 % 41 - 20
  let delay = base + base * jitter_percent / 100
  let delay = if delay > RETRY_MAX_DELAY_MILLIS {
    RETRY_MAX_DELAY_MILLIS
  } else {
    delay
  }
  if delay < 1 {
    1
  } else {
    delay
  }
}

// A response read under the configured size limit. The body is only kept for
// HTTP 200 responses, since only 200 carries an OTLP response body. Other 2xx
// responses are successful without a body and are not read, while error
// response bodies are still read under the limit so an oversized error body
// cannot bypass it.

///|
priv enum LimitedHttpResponse {
  WithBody(Bytes)
  WithoutBody(@http.Response)
  TooLarge
}

///|
const RESPONSE_BUFFER_INITIAL_CAPACITY : Int32 = 65536

// POST `body` and read at most `max_response_size` response bytes. Reading
// through the streaming client keeps the limit effective before the whole
// body (including a gzip-expanded body) has been buffered, for HTTP 200 and
// error responses. Other 2xx responses are successful without a body, so they
// are not read and cannot fail the response size limit.

///|
async fn read_limited_response_body(
  client : @http.Client,
  max_response_size : Int32,
) -> Bytes? {
  let initial_capacity = if max_response_size < RESPONSE_BUFFER_INITIAL_CAPACITY {
    max_response_size
  } else {
    RESPONSE_BUFFER_INITIAL_CAPACITY
  }
  let mut buffer = FixedArray::make(initial_capacity, b'\x00')
  let mut total = 0
  while total < max_response_size {
    if total == buffer.length() {
      let grown_capacity = if buffer.length() <= max_response_size / 2 {
        buffer.length() * 2
      } else {
        max_response_size
      }
      let grown = FixedArray::make(grown_capacity, b'\x00')
      buffer.blit_to(grown, len=total)
      buffer = grown
    }
    let read = client.read(
      buffer,
      offset=total,
      max_len=buffer.length() - total,
    )
    if read == 0 {
      break
    }
    total = total + read
  }
  // An exact-size body is valid; only a further byte proves that the limit
  // was exceeded.
  if total == max_response_size {
    let extra = FixedArray::make(1, b'\x00')
    if client.read(extra) > 0 {
      return None
    }
  }
  Some(buffer.unsafe_reinterpret_as_bytes()[:total].to_owned())
}

///|
async fn post_with_response_limit(
  url : String,
  body : Bytes,
  headers : Map[@http.CaseInsensitiveString, String],
  max_response_size : Int32,
) -> LimitedHttpResponse {
  let client = @http.post_stream(url, headers~)
  defer client.close()
  client.write(body)
  let response = client.end_request()
  // OTLP treats every 2xx as a successful export and defines a response body
  // only for HTTP 200. Ignore a body on any other 2xx status rather than
  // reading it or applying the response size limit to it.
  if response.code != 200 && is_success_status(response.code) {
    return WithoutBody(response)
  }
  let read_result = Ok(read_limited_response_body(client, max_response_size)) catch {
    error => Err(error)
  }
  match read_result {
    Ok(Some(response_body)) =>
      if response.code != 200 {
        WithoutBody(response)
      } else {
        WithBody(response_body)
      }
    Ok(None) => TooLarge
    Err(error) =>
      // The response status is already known. A truncated error body must not
      // turn a permanent HTTP failure into a retried transport failure.
      if response.code != 200 {
        WithoutBody(response)
      } else {
        raise error
      }
  }
}
// Shared request loop of `post_trace_request` and
// `OtlpHttpAsyncExporter::export_batch`: the caller has already validated the
// configuration, compressed the body when needed and built the headers. Both
// `http/protobuf` and `http/json` bodies are supported; the response is
// decoded with the matching encoding. Network errors and retryable statuses
// (408, 429, 502, 503, 504) are retried up to `config.max_retries` times. The
// delay before a retry is taken from the response's `Retry-After` header when
// it holds a number of seconds or an HTTP date, and an exponentially
// increasing, jittered backoff is used otherwise.

///|
async fn post_trace_request_with_headers(
  config : @otlp.OtlpHttpConfig,
  body : Bytes,
  headers : Map[@http.CaseInsensitiveString, String],
  max_response_size : Int32,
  deadline : UInt64?,
) -> @sdk.ExportResult {
  let json = @otlp.is_json_protocol(config.protocol)
  let url = config.request_url()
  let max_retries = config.effective_max_retries()
  // The OTLP exporter timeout is one overall budget for the whole export: it
  // covers encoding, compression, every request attempt and every wait
  // between retries and is never reset for a new attempt. A zero value
  // explicitly means "no timeout".
  let mut attempt = 0
  let mut last_failure = ""
  let mut retry_after : Int32? = None
  while attempt <= max_retries {
    if attempt > 0 {
      let delay = match retry_after {
        Some(value) => value
        None => retry_backoff_millis(attempt)
      }
      // The wait between retries is also bounded by the remaining overall
      // budget. A wait that would overrun the deadline is shortened; the next
      // loop iteration then reports the timeout instead of sending again.
      let wait = match deadline {
        Some(value) => {
          let remaining = remaining_timeout_millis(value)
          if remaining <= 0 {
            return export_timeout_failure(last_failure)
          }
          if delay > remaining {
            remaining
          } else {
            delay
          }
        }
        None => delay
      }
      if wait > 0 {
        @async.sleep(wait)
      }
    }
    retry_after = None
    // Each request attempt is bounded by whatever is left of the overall
    // budget, not by a fresh copy of the configured timeout.
    let attempt_timeout = match deadline {
      Some(value) => {
        let remaining = remaining_timeout_millis(value)
        if remaining <= 0 {
          return export_timeout_failure(last_failure)
        }
        remaining
      }
      None => 0
    }
    // The HTTP client adds transport headers (at least `Host`) by mutating the
    // map it receives. Hand it a fresh copy for every attempt so the cached
    // exporter headers stay unchanged across retries and concurrent exports.
    let request_headers = headers.copy()
    let mut outcome : LimitedHttpResponse? = None
    let timed_out = try {
      let post = () => {
        post_with_response_limit(url, body, request_headers, max_response_size)
      }
      if attempt_timeout > 0 {
        match @async.with_timeout_opt(attempt_timeout, post) {
          Some(response) => {
            outcome = Some(response)
            false
          }
          None => true
        }
      } else {
        outcome = Some(post())
        false
      }
    } catch {
      error => {
        last_failure = "OTLP request to " +
          url +
          " failed: " +
          error.to_string()
        false
      }
    }
    if timed_out {
      last_failure = "OTLP request to " + url + " failed: TimeoutError"
      return export_timeout_failure(last_failure)
    }
    match outcome {
      Some(WithBody(response_body)) =>
        if json {
          return @otlp.decode_export_response_json(
            response_body,
            max_size=max_response_size,
          )
        } else {
          return @otlp.decode_export_response(
            response_body,
            max_size=max_response_size,
          )
        }
      Some(WithoutBody(response)) => {
        if is_success_status(response.code) {
          return @sdk.ExportSuccess
        }
        last_failure = "OTLP export failed with HTTP status " +
          response.code.to_string()
        if !is_retryable_status(response.code) {
          return @sdk.ExportFailure(last_failure)
        }
        match response.headers.get(@http.CaseInsensitiveString("retry-after")) {
          Some(value) => retry_after = retry_after_millis(value)
          None => ()
        }
      }
      Some(TooLarge) =>
        return @otlp.response_size_limit_failure(max_response_size)
      None => ()
    }
    attempt = attempt + 1
  }
  @sdk.ExportFailure(last_failure)
}

// Outcome of validating and encoding a trace request before it is sent.

///|
priv enum PreparedTraceBody {
  // The body is ready; the flag says whether it still needs gzip compression.
  Ready(Bytes, Bool)
  // Every span was skipped or the caller supplied an empty body.
  NothingToSend
  // The configuration or the encoded body cannot be exported.
  Rejected(@sdk.ExportResult)
}

// Validate the configuration, encode the request body, and enforce the
// request size limit. `encode` runs only after the configuration is known to
// be usable, so an unsupported protocol never pays for encoding.

///|
fn prepare_trace_body(
  config : @otlp.OtlpHttpConfig,
  max_request_size : Int32,
  encode : () -> Bytes,
) -> PreparedTraceBody {
  if !@otlp.is_supported_protocol(@otlp.effective_protocol(config.protocol)) {
    return Rejected(
      @sdk.ExportFailure("unsupported OTLP protocol: " + config.protocol),
    )
  }
  let compression = @otlp.effective_compression(config.compression)
  let gzip = is_gzip_compression(compression)
  if !gzip && compression != "none" {
    return Rejected(
      @sdk.ExportFailure("unsupported OTLP compression: " + config.compression),
    )
  }
  let body = encode()
  if body.length() == 0 {
    return NothingToSend
  }
  // The limit applies to the encoded message before gzip compression.
  if body.length() > max_request_size {
    return Rejected(@otlp.request_size_limit_failure(max_request_size))
  }
  Ready(body, gzip)
}

// gzip-compress `body`, returning `None` when compression fails.

///|
async fn gzip_body(body : Bytes) -> Bytes? {
  Some(gzip_compress(body)) catch {
    _ => None
  }
}

// Compress the prepared body when needed and send it with `headers`.

///|
async fn send_prepared_trace_body(
  config : @otlp.OtlpHttpConfig,
  body : Bytes,
  gzip : Bool,
  headers : Map[@http.CaseInsensitiveString, String],
  max_response_size : Int32,
  deadline : UInt64?,
) -> @sdk.ExportResult {
  let body = if gzip {
    // Compression is part of the export and shares the overall timeout
    // budget, so it must not run past the configured deadline.
    let compressed = match deadline {
      Some(value) => {
        let remaining = remaining_timeout_millis(value)
        if remaining <= 0 {
          return export_timeout_failure("")
        }
        // `gzip_body` catches ordinary compression errors, while task
        // cancellation is not catchable and therefore still surfaces as a
        // timeout here.
        match @async.with_timeout_opt(remaining, () => gzip_body(body)) {
          Some(result) => result
          None => return export_timeout_failure("")
        }
      }
      None => gzip_body(body)
    }
    match compressed {
      Some(payload) => payload
      None =>
        return @sdk.ExportFailure(
          "failed to gzip-compress the OTLP request body",
        )
    }
  } else {
    body
  }
  post_trace_request_with_headers(
    config, body, headers, max_response_size, deadline,
  )
}

// Normalize the optional request and response size limits. A non-positive
// value selects the OTLP default for that direction.

///|
fn normalize_size_limits(
  max_request_size : Int32?,
  max_response_size : Int32?,
) -> (Int32, Int32) {
  (
    @otlp.normalize_size_limit(
      max_request_size,
      @otlp.OTLP_DEFAULT_MAX_REQUEST_SIZE,
    ),
    @otlp.normalize_size_limit(
      max_response_size,
      @otlp.OTLP_DEFAULT_MAX_RESPONSE_SIZE,
    ),
  )
}

// Validate `config`, encode the body with `encode`, and send the result.
// Encoding is skipped when the configuration cannot be used, and an empty
// body is a successful no-op rather than an empty HTTP request.

///|
async fn export_prepared_trace_body(
  config : @otlp.OtlpHttpConfig,
  max_request_size : Int32,
  max_response_size : Int32,
  encode : () -> Bytes,
) -> @sdk.ExportResult {
  // Start the overall budget before encoding so encoding time counts toward
  // the export timeout.
  let deadline = export_deadline(config)
  match prepare_trace_body(config, max_request_size, encode) {
    Rejected(result) => result
    NothingToSend => @sdk.ExportSuccess
    Ready(body, gzip) =>
      send_prepared_trace_body(
        config,
        body,
        gzip,
        request_headers(config, gzip),
        max_response_size,
        deadline,
      )
  }
}

// POST an already encoded `ExportTraceServiceRequest` body to the configured
// trace endpoint and interpret the response, building the request headers
// from `config` and compressing the body first when `config.compression` is
// `gzip`.

///|
pub async fn post_trace_request(
  config : @otlp.OtlpHttpConfig,
  body : Bytes,
  max_request_size? : Int32,
  max_response_size? : Int32,
) -> @sdk.ExportResult {
  let (max_request_size, max_response_size) = normalize_size_limits(
    max_request_size, max_response_size,
  )
  export_prepared_trace_body(config, max_request_size, max_response_size, fn() {
    body
  })
}

// Encode `spans` with the OTLP/HTTP encoding selected by `config.protocol`.

///|
fn encode_trace_body(
  config : @otlp.OtlpHttpConfig,
  spans : Array[@sdk.SpanData],
) -> Bytes {
  if @otlp.is_json_protocol(config.protocol) {
    @otlp.encode_trace_request_json(spans)
  } else {
    @otlp.encode_trace_request(spans)
  }
}

// Encode and export the given spans over OTLP/HTTP, using the encoding
// selected by `config.protocol`. Exporting an empty array is a no-op success.

///|
pub async fn export_spans(
  config : @otlp.OtlpHttpConfig,
  spans : Array[@sdk.SpanData],
  max_request_size? : Int32,
  max_response_size? : Int32,
) -> @sdk.ExportResult {
  if spans.length() == 0 {
    return @sdk.ExportSuccess
  }
  let (max_request_size, max_response_size) = normalize_size_limits(
    max_request_size, max_response_size,
  )
  export_prepared_trace_body(config, max_request_size, max_response_size, fn() {
    encode_trace_body(config, spans)
  })
}

// An async span exporter over OTLP/HTTP. Use it with an async flush loop
// (for example `export_spans` inside `@async.with_task_group`).

///|
pub struct OtlpHttpAsyncExporter {
  config : @otlp.OtlpHttpConfig
  // Request headers derived from `config`.
  headers : Map[@http.CaseInsensitiveString, String]
  max_request_size : Int32
  max_response_size : Int32
}

// Create an exporter that sends spans to `config`.

///|
pub fn OtlpHttpAsyncExporter::new(
  config : @otlp.OtlpHttpConfig,
  max_request_size? : Int32,
  max_response_size? : Int32,
) -> OtlpHttpAsyncExporter {
  // Snapshot the header map so that mutating the caller's config after
  // construction cannot change the exporter's configuration or its cached
  // request headers.
  let config = { ..config, headers: config.headers.copy(), }
  let (max_request_size, max_response_size) = normalize_size_limits(
    max_request_size, max_response_size,
  )
  {
    config,
    headers: request_headers(config, is_gzip_compression(config.compression)),
    max_request_size,
    max_response_size,
  }
}

// The exporter configuration, as an isolated copy: mutating the returned
// header map cannot change the exporter or its cached request headers.

///|
pub fn OtlpHttpAsyncExporter::config(
  self : OtlpHttpAsyncExporter,
) -> @otlp.OtlpHttpConfig {
  { ..self.config, headers: self.config.headers.copy(), }
}

// Export a batch of finished spans.

///|
pub async fn OtlpHttpAsyncExporter::export_batch(
  self : OtlpHttpAsyncExporter,
  spans : Array[@sdk.SpanData],
) -> @sdk.ExportResult {
  if spans.length() == 0 {
    return @sdk.ExportSuccess
  }
  let config = self.config
  // Start the overall budget before encoding so encoding time counts toward
  // the export timeout.
  let deadline = export_deadline(config)
  match
    prepare_trace_body(config, self.max_request_size, fn() {
      encode_trace_body(config, spans)
    }) {
    Rejected(result) => result
    NothingToSend => @sdk.ExportSuccess
    Ready(body, gzip) =>
      send_prepared_trace_body(
        config,
        body,
        gzip,
        self.headers,
        self.max_response_size,
        deadline,
      )
  }
}
