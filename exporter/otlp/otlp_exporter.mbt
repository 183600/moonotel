// OTLP/HTTP trace exporter.
//
// The exporter encodes spans as an `ExportTraceServiceRequest` body — binary
// protobuf by default, or the JSON mapping when `protocol` is `http/json` —
// and POSTs it to `<endpoint>/v1/traces`. HTTP transport is injected, so the
// exporter works on any target and can be wired to `moonbitlang/async/http`,
// a test double, or any other client.

// Response returned by an injected transport. A non-positive status code
// reports a transport-level failure (no HTTP response was received), which is
// retried like the OTLP transient statuses.

///|
pub(all) struct TransportResponse {
  status_code : Int32
  body : Bytes
}

/// HTTP transport: `(url, headers, body) -> response`.
///
/// The transport runs synchronously inside `export_spans_http` (including its
/// retry loop) and the exporter cannot cancel it, so an injected transport is
/// expected to enforce its own timeout/deadline. `timeout_millis` from
/// `OtlpHttpConfig` is honored by the async exporter
/// (`183600/moonotel/exporter/otlp_async`), not by this synchronous path.

///|
pub type Transport = (String, Map[String, String], Bytes) -> TransportResponse

// Exporter configuration, following the OTEL_EXPORTER_OTLP_* environment
// variables. `endpoint` is a base URL; `traces_endpoint` (when present) is the
// full signal-specific URL set via OTEL_EXPORTER_OTLP_TRACES_ENDPOINT and is
// used verbatim, except that a URL without a path part is sent to `/`.

///|
pub(all) struct OtlpHttpConfig {
  endpoint : String
  traces_endpoint : String?
  headers : Map[String, String]
  timeout_millis : Int32
  compression : String
  protocol : String
  max_retries : Int32
}

// The default OTLP/HTTP protocol: binary protobuf.

///|
pub const OTLP_HTTP_PROTOBUF_PROTOCOL : String = "http/protobuf"

// The JSON OTLP/HTTP protocol.

///|
pub const OTLP_HTTP_JSON_PROTOCOL : String = "http/json"

// Default `User-Agent` header value. The OTLP exporter specification asks
// protocol exporters to identify themselves, their language and their version
// (`OTel-OTLP-Exporter-<Language>/<Version>`).
// https://opentelemetry.io/docs/specs/otel/protocol/exporter/#user-agent

///|
pub fn default_user_agent() -> String {
  "OTel-OTLP-Exporter-MoonBit/" + @sdk.SDK_VERSION
}

// Number of retries used when `max_retries` is not set explicitly. OTLP
// requires transient errors (408/429/502/503/504 and transport failures) to be
// retried, so retries are enabled by default.

///|
const DEFAULT_MAX_RETRIES : Int32 = 3

// Default request timeout. Zero explicitly means "no timeout"; a negative
// programmatic value falls back to this default.

///|
const DEFAULT_TIMEOUT_MILLIS : Int32 = 10000

// Normalize a programmatic timeout. Zero explicitly disables the timeout and
// a negative value falls back to the default; the same rule is applied by the
// constructor, `effective_timeout_millis` and configs built from public fields.

///|
fn normalize_timeout_millis(value : Int32) -> Int32 {
  if value < 0 {
    DEFAULT_TIMEOUT_MILLIS
  } else {
    value
  }
}

// Normalize a programmatic retry count. Negative values mean "no retries", as
// documented by `OtlpHttpConfig::new`.

///|
fn normalize_max_retries(value : Int32) -> Int32 {
  if value < 0 {
    0
  } else {
    value
  }
}

// Default maximum sizes of OTLP request and response messages, in bytes.

///|
pub const OTLP_DEFAULT_MAX_REQUEST_SIZE : Int32 = 67108864

///|
pub const OTLP_DEFAULT_MAX_RESPONSE_SIZE : Int32 = 4194304

// Whether `protocol` is one of the OTLP/HTTP encodings supported by this
// exporter (`http/protobuf` and `http/json`). Other values (for example
// `grpc`) are rejected at export time.

///|
pub fn is_supported_protocol(protocol : String) -> Bool {
  let protocol = normalize_enum(protocol)
  protocol == OTLP_HTTP_PROTOBUF_PROTOCOL || protocol == OTLP_HTTP_JSON_PROTOCOL
}

// The `Content-Type` of an OTLP/HTTP request for `protocol`.

///|
pub fn content_type_for_protocol(protocol : String) -> String {
  if is_json_protocol(protocol) {
    "application/json"
  } else {
    "application/x-protobuf"
  }
}

// Enum-valued environment variables are matched case-insensitively. Values
// are trimmed so that values such as `" HTTP/JSON "` are accepted as well.

///|
pub fn normalize_enum(value : String) -> String {
  value.trim().to_owned().to_lower()
}

// Whether `protocol` selects the OTLP/JSON mapping.

///|
pub fn is_json_protocol(protocol : String) -> Bool {
  normalize_enum(protocol) == OTLP_HTTP_JSON_PROTOCOL
}

// Whether `value` is a compression value recognized by the OTLP exporter
// specification. Unrecognized environment values are ignored, so the generic
// setting (or the default) is used instead.

///|
fn is_recognized_compression(value : String) -> Bool {
  let normalized = normalize_enum(value)
  normalized == "none" || normalized == "gzip"
}

// Whether `value` is one of the protocol values defined by the OTLP
// specification. `grpc` is recognized even though this HTTP-only exporter
// rejects it at export time, so an explicit `grpc` setting is not silently
// replaced by the generic value.

///|
fn is_recognized_protocol(value : String) -> Bool {
  let normalized = normalize_enum(value)
  normalized == "grpc" ||
  normalized == OTLP_HTTP_PROTOBUF_PROTOCOL ||
  normalized == OTLP_HTTP_JSON_PROTOCOL
}

// Normalize an enum-valued setting and substitute `default` when it is blank.
// Protocol and compression use the same rule, differing only in the default.

///|
fn effective_enum(value : String, default : String) -> String {
  let normalized = normalize_enum(value)
  if normalized == "" {
    default
  } else {
    normalized
  }
}

// The protocol actually used for an export. A blank programmatic value falls
// back to the OTLP default (`http/protobuf`), matching `OtlpHttpConfig::new`
// and the environment-variable path even when the config was built directly.

///|
pub fn effective_protocol(protocol : String) -> String {
  effective_enum(protocol, OTLP_HTTP_PROTOBUF_PROTOCOL)
}

// The compression actually used for an export. A blank programmatic value
// means `none`; any other unsupported value is rejected at export time.

///|
pub fn effective_compression(compression : String) -> String {
  effective_enum(compression, "none")
}

// A trimmed copy of `value`, or `None` when the value is blank. Programmatic
// and environment-provided strings are normalized the same way.

///|
fn non_blank_trimmed(value : StringView) -> String? {
  let trimmed = value.trim()
  if trimmed == "" {
    None
  } else {
    Some(trimmed.to_owned())
  }
}

// The request timeout actually used for an export. A negative programmatic
// value falls back to the 10s default, matching `OtlpHttpConfig::new`; zero
// explicitly disables the timeout. This matters for a config built directly
// from the public fields, which has not passed through the constructor.

///|
pub fn OtlpHttpConfig::effective_timeout_millis(self : OtlpHttpConfig) -> Int32 {
  normalize_timeout_millis(self.timeout_millis)
}

// The retry count actually used for an export. A negative programmatic value
// means no retries, matching `OtlpHttpConfig::new`; this matters for a config
// built directly from the public fields, which has not passed through the
// constructor.

///|
pub fn OtlpHttpConfig::effective_max_retries(self : OtlpHttpConfig) -> Int32 {
  normalize_max_retries(self.max_retries)
}

///|
pub fn normalize_size_limit(limit : Int32?, default : Int32) -> Int32 {
  match limit {
    Some(value) => if value <= 0 { default } else { value }
    None => default
  }
}

// Human-readable size for a configured limit: the named default or the exact
// byte count for a custom value.

///|
fn size_limit_label(
  limit : Int32,
  default_limit : Int32,
  default_label : String,
) -> String {
  if limit == default_limit {
    default_label
  } else {
    limit.to_string() + "-byte"
  }
}

///|
pub fn request_size_limit_failure(limit : Int32) -> @sdk.ExportResult {
  let label = size_limit_label(limit, OTLP_DEFAULT_MAX_REQUEST_SIZE, "64 MiB")
  @sdk.ExportFailure("OTLP request body exceeds the " + label + " limit")
}

// Whether a code unit is an HTTP token character (RFC 9110 `tchar`). Header
// names must be non-empty tokens; names containing whitespace, `:`, control
// characters or non-ASCII text cannot be sent as HTTP fields.

///|
fn is_http_token_code(code : Int32) -> Bool {
  (code >= 0x30 && code <= 0x39) ||
  (code >= 0x41 && code <= 0x5A) ||
  (code >= 0x61 && code <= 0x7A) ||
  code == 0x21 ||
  (code >= 0x23 && code <= 0x27) ||
  code == 0x2A ||
  code == 0x2B ||
  code == 0x2D ||
  code == 0x2E ||
  code == 0x5E ||
  code == 0x5F ||
  code == 0x60 ||
  code == 0x7C ||
  code == 0x7E
}

// Whether `name` is a valid HTTP header name (a non-empty RFC 9110 token).

///|
pub fn is_valid_http_header_name(name : StringView) -> Bool {
  let len = name.length()
  if len == 0 {
    return false
  }
  let mut i = 0
  while i < len {
    if !is_http_token_code(name.unsafe_get(i).to_int()) {
      return false
    }
    i = i + 1
  }
  true
}

// Whether `value` is well-formed UTF-16. A configured header is forwarded to
// a UTF-8 transport, and an unpaired surrogate cannot be encoded; dropping the
// header is better than aborting the export. Complete surrogate pairs are
// valid non-ASCII field text.

///|
fn has_valid_utf16(value : String) -> Bool {
  let len = value.length()
  let mut i = 0
  while i < len {
    let code = value.unsafe_get(i).to_int()
    if code >= 0xD800 && code <= 0xDBFF {
      if i + 1 >= len {
        return false
      }
      let low = value.unsafe_get(i + 1).to_int()
      if low < 0xDC00 || low > 0xDFFF {
        return false
      }
      i = i + 2
    } else if code >= 0xDC00 && code <= 0xDFFF {
      return false
    } else {
      i = i + 1
    }
  }
  true
}

// Whether `value` can be sent as an HTTP field value. HTTP forbids CR, LF and
// NUL because they delimit fields, and every other control character except
// HTAB is rejected, including Unicode C1 controls. Printable non-ASCII text is
// allowed (obs-text).

///|
pub fn is_valid_http_header_value(value : String) -> Bool {
  let len = value.length()
  let mut i = 0
  while i < len {
    let code = value.unsafe_get(i).to_int()
    if code == 0x00 || code == 0x0A || code == 0x0D || code == 0x7F {
      return false
    }
    if (code < 0x20 && code != 0x09) || (code >= 0x80 && code <= 0x9F) {
      return false
    }
    i = i + 1
  }
  has_valid_utf16(value)
}

// Create a configuration with sensible defaults
// (endpoint `http://localhost:4318`, no compression, `http/protobuf`, 10s
// timeout, 3 retries for retryable statuses). When `traces_endpoint` is given
// it is the full trace URL and takes precedence over `endpoint`; a URL without
// a path part is sent to the root path `/`.
//
// Invalid boundary values fall back to those defaults: a negative timeout is
// invalid (0 explicitly means "no timeout"), a negative retry count means no
// retries, and blank endpoint or enum values are treated as unset, matching the
// environment-variable path.

///|
pub fn OtlpHttpConfig::new(
  endpoint? : String,
  traces_endpoint? : String,
  headers? : Map[String, String],
  timeout_millis? : Int32,
  compression? : String,
  protocol? : String,
  max_retries? : Int32,
) -> OtlpHttpConfig {
  let retries = max_retries.unwrap_or(DEFAULT_MAX_RETRIES)
  let timeout = timeout_millis.unwrap_or(DEFAULT_TIMEOUT_MILLIS)
  let compression = effective_compression(compression.unwrap_or(""))
  let protocol = effective_protocol(protocol.unwrap_or(""))
  let endpoint = match non_blank_trimmed(endpoint.unwrap_or("")) {
    Some(value) => value
    None => "http://localhost:4318"
  }
  let traces_endpoint = match traces_endpoint {
    Some(value) => non_blank_trimmed(value)
    None => None
  }
  {
    endpoint,
    traces_endpoint,
    // The config owns a snapshot of the headers: mutating the caller's map
    // afterwards cannot change what an exporter built from this config sends.
    headers: match headers {
      Some(values) => valid_header_snapshot(values)
      None => Map([])
    },
    timeout_millis: normalize_timeout_millis(timeout),
    compression,
    protocol,
    max_retries: normalize_max_retries(retries),
  }
}

// Apply a programmatic base-endpoint override to this configuration. A blank
// value is treated as unset, so it neither replaces the configured endpoint
// nor suppresses a signal-specific `traces_endpoint`. A non-blank value
// replaces the base endpoint and clears `traces_endpoint`, because the caller
// asked to send to that base URL rather than to the environment's full trace
// URL. The original config is unchanged.

///|
pub fn OtlpHttpConfig::with_endpoint_override(
  self : OtlpHttpConfig,
  endpoint? : String,
) -> OtlpHttpConfig {
  let copy = { ..self, headers: self.headers.copy(), }
  match non_blank_trimmed(endpoint.unwrap_or("")) {
    Some(value) => { ..copy, endpoint: value, traces_endpoint: None, }
    None => copy
  }
}

// Merge `headers` into this configuration's headers, returning a new config.
// HTTP header names are case-insensitive, so an override replaces any existing
// header with the same spelling regardless of casing. The original config is
// unchanged, which lets `setup` layer programmatic headers over the values
// read from the `OTEL_EXPORTER_OTLP_*_HEADERS` environment variables.

///|
pub fn OtlpHttpConfig::with_headers(
  self : OtlpHttpConfig,
  headers : Map[String, String],
) -> OtlpHttpConfig {
  let merged = self.headers.copy()
  merge_valid_headers(merged, headers)
  { ..self, headers: merged, }
}

// Reverse table: the 0-15 value of each ASCII hex digit, -1 for every other
// code unit below 128.

///|
let hex_value : FixedArray[Int32] = build_hex_value()

///|
fn build_hex_value() -> FixedArray[Int32] {
  let table : FixedArray[Int32] = FixedArray::make(128, -1)
  let mut i = 0
  while i < 10 {
    table.unsafe_set(48 + i, i)
    i = i + 1
  }
  let mut j = 0
  while j < 6 {
    table.unsafe_set(65 + j, 10 + j)
    table.unsafe_set(97 + j, 10 + j)
    j = j + 1
  }
  table
}

// Value of one ASCII hex digit (0-15), or -1 for any other code unit. Shared
// by header percent-decoding and JSON response parsing.

///|
fn hex_nibble_value(code : Int32) -> Int32 {
  if code >= 0 && code < 128 {
    hex_value.unsafe_get(code)
  } else {
    -1
  }
}

// Decode the `%XX` sequences used by `OTEL_EXPORTER_OTLP_HEADERS` values.
// The header format follows W3C Baggage, where values are percent-encoded.
// Invalid sequences are kept verbatim; keys are not decoded.

///|
fn decode_header_value(value : StringView) -> String {
  if value.find("%") is None {
    return value.to_owned()
  }
  let len = value.length()
  let bytes : Array[Byte] = Array(capacity=len)
  let mut i = 0
  while i < len {
    let c = value.unsafe_get(i).unsafe_to_char()
    if c == '%' && i + 2 < len {
      let hi = hex_nibble_value(value.unsafe_get(i + 1).to_int())
      let lo = hex_nibble_value(value.unsafe_get(i + 2).to_int())
      if hi >= 0 && lo >= 0 {
        bytes.push((hi * 16 + lo).to_byte())
        i = i + 3
        continue
      }
    }
    let code = c.to_int()
    if code < 0x80 {
      // ASCII characters encode to a single UTF-8 byte.
      bytes.push(code.to_byte())
      i = i + 1
    } else {
      // Encode a whole run of non-ASCII code units together so that surrogate
      // pairs are encoded as one character.
      let run_start = i
      let mut j = i
      while j < len {
        if value.unsafe_get(j).to_int() < 0x80 {
          break
        }
        j = j + 1
      }
      for byte in encode_utf8_lossy(value.clamped_view(start=run_start, end=j)) {
        bytes.push(byte)
      }
      i = j
    }
  }
  @utf8.decode_lossy(Bytes::from_array(bytes).exact_view())
}

// Store a header, replacing any existing header whose name differs only by
// case. HTTP header names are case-insensitive, so `X-Token` and `x-token`
// must not be sent as two distinct headers.

///|
fn set_header(
  headers : Map[String, String],
  key : String,
  value : String,
) -> Unit {
  let normalized = key.to_lower()
  let stale : Array[String] = []
  for existing, _ in headers {
    if existing.to_lower() == normalized {
      stale.push(existing)
    }
  }
  for existing in stale {
    headers.remove(existing)
  }
  headers.set(key, value)
}

// Copy the headers that can be represented as HTTP fields into a new map.

///|
fn valid_header_snapshot(values : Map[String, String]) -> Map[String, String] {
  let snapshot : Map[String, String] = Map(
    [],
    capacity=map_capacity_for_entries(values.length()),
  )
  merge_valid_headers(snapshot, values)
  snapshot
}

// Add the headers that can be represented as HTTP fields to `target`,
// replacing same-named entries case-insensitively.

///|
fn merge_valid_headers(
  target : Map[String, String],
  values : Map[String, String],
) -> Unit {
  for key, value in values {
    if is_valid_http_header_name(key) && is_valid_http_header_value(value) {
      set_header(target, key, value)
    }
  }
}

///|
fn parse_headers(value : String) -> Map[String, String] {
  let headers = Map([])
  for pair in value.split(",") {
    match pair.trim().split_once("=") {
      Some((key, header_value)) => {
        let trimmed_key = key.trim()
        let trimmed_value = header_value.trim()
        // Validate the raw value before decoding: lossy decoding must not turn
        // an unpaired surrogate into a valid replacement character.
        let raw_value_is_valid = is_valid_http_header_value(
          trimmed_value.to_owned(),
        )
        let value = decode_header_value(trimmed_value)
        // Malformed names and values are not representable as HTTP fields
        // (and a CR/LF in a value would split the request into extra fields),
        // so drop the pair instead of forwarding it to the transport.
        if raw_value_is_valid &&
          is_valid_http_header_name(trimmed_key) &&
          is_valid_http_header_value(value) {
          set_header(headers, trimmed_key.to_owned(), value)
        }
      }
      None => ()
    }
  }
  headers
}

// The value of the environment variable `name` when it is set and not blank,
// `None` otherwise (an empty value is treated as unset, as OTLP requires).

///|
fn non_blank_env_value(name : String) -> String? {
  match @env.get_env_var(name) {
    Some(value) => non_blank_trimmed(value)
    None => None
  }
}

// Parse the timeout environment variable `name`. `None` when the variable is
// unset, blank, negative or not an integer, so that the caller can continue
// with the next fallback. A zero timeout means "no timeout" per the
// OpenTelemetry configuration specification.

///|
fn parse_timeout_decimal(value : StringView) -> Int32? {
  let len = value.length()
  if len == 0 {
    return None
  }
  let mut number = 0
  let mut i = 0
  while i < len {
    let code = value.unsafe_get(i).to_int()
    if code < 0x30 || code > 0x39 {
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

///|
fn parse_timeout_env(name : String) -> Int32? {
  match @env.get_env_var(name) {
    Some(value) => parse_timeout_decimal(value.trim())
    None => None
  }
}

// The value of the signal-specific environment variable, falling back to its
// generic counterpart. Both are treated like other OTLP enum values: absent,
// blank or unrecognized values are ignored, as required by the OpenTelemetry
// environment variable specification.

///|
fn signal_or_generic_enum(
  signal_name : String,
  generic_name : String,
  is_recognized : (String) -> Bool,
) -> String? {
  match non_blank_env_value(signal_name) {
    Some(value) =>
      if is_recognized(value) {
        Some(value)
      } else {
        generic_enum_value(generic_name, is_recognized)
      }
    None => generic_enum_value(generic_name, is_recognized)
  }
}

///|
fn generic_enum_value(
  name : String,
  is_recognized : (String) -> Bool,
) -> String? {
  match non_blank_env_value(name) {
    Some(value) => if is_recognized(value) { Some(value) } else { None }
    None => None
  }
}

// The timeout from the signal-specific environment variable, falling back to
// the generic one when the specific value is absent or invalid.

///|
fn signal_or_generic_timeout(
  signal_name : String,
  generic_name : String,
) -> Int32? {
  match parse_timeout_env(signal_name) {
    Some(value) => Some(value)
    None => parse_timeout_env(generic_name)
  }
}

// Build a configuration from the standard OTLP environment variables:
// OTEL_EXPORTER_OTLP_ENDPOINT, OTEL_EXPORTER_OTLP_TRACES_ENDPOINT,
// OTEL_EXPORTER_OTLP_HEADERS, OTEL_EXPORTER_OTLP_TRACES_HEADERS,
// OTEL_EXPORTER_OTLP_COMPRESSION, OTEL_EXPORTER_OTLP_TRACES_COMPRESSION,
// OTEL_EXPORTER_OTLP_PROTOCOL, OTEL_EXPORTER_OTLP_TRACES_PROTOCOL,
// OTEL_EXPORTER_OTLP_TIMEOUT and OTEL_EXPORTER_OTLP_TRACES_TIMEOUT
// (timeouts in milliseconds). Signal-specific variables take precedence over
// their generic counterparts. Unrecognized enum values are ignored, so the
// generic variable (or the default) applies instead.

///|
pub fn OtlpHttpConfig::from_env() -> OtlpHttpConfig {
  // An empty (or blank) environment variable is treated as unset.
  let endpoint = non_blank_env_value("OTEL_EXPORTER_OTLP_ENDPOINT")
  let traces_endpoint = non_blank_env_value(
    "OTEL_EXPORTER_OTLP_TRACES_ENDPOINT",
  )
  let headers = match non_blank_env_value("OTEL_EXPORTER_OTLP_HEADERS") {
    Some(value) => parse_headers(value)
    None => Map([])
  }
  match non_blank_env_value("OTEL_EXPORTER_OTLP_TRACES_HEADERS") {
    Some(value) => {
      let specific = parse_headers(value)
      for key, header_value in specific {
        // Signal-specific headers override generic headers even when the
        // two spellings differ only by case.
        set_header(headers, key, header_value)
      }
    }
    None => ()
  }
  let compression = signal_or_generic_enum(
    "OTEL_EXPORTER_OTLP_TRACES_COMPRESSION",
    "OTEL_EXPORTER_OTLP_COMPRESSION",
    fn(value) { is_recognized_compression(value) },
  )
  let protocol = signal_or_generic_enum(
    "OTEL_EXPORTER_OTLP_TRACES_PROTOCOL",
    "OTEL_EXPORTER_OTLP_PROTOCOL",
    fn(value) { is_recognized_protocol(value) },
  )
  let timeout_millis = signal_or_generic_timeout(
    "OTEL_EXPORTER_OTLP_TRACES_TIMEOUT", "OTEL_EXPORTER_OTLP_TIMEOUT",
  ).unwrap_or(DEFAULT_TIMEOUT_MILLIS)
  // Build through the constructor so environment values and programmatic
  // values share the same normalization and header snapshotting.
  OtlpHttpConfig::new(
    endpoint=endpoint.unwrap_or(""),
    traces_endpoint=traces_endpoint.unwrap_or(""),
    headers~,
    timeout_millis~,
    compression=compression.unwrap_or(""),
    protocol=protocol.unwrap_or(""),
    max_retries=DEFAULT_MAX_RETRIES,
  )
}

// Full URL of the trace export endpoint. The signal-specific
// `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT` value is used verbatim, except that a
// URL without a path part is sent to the root path `/` as required by the
// OTLP/HTTP specification; otherwise `/v1/traces` is appended to the base
// endpoint.
//
// Per the OTLP specification `OTEL_EXPORTER_OTLP_ENDPOINT` is a base URL, not
// a signal URL. Users still sometimes pass the full `.../v1/traces` URL; in
// that case we do not append the path a second time. This keeps both forms
// working instead of silently POSTing to `.../v1/traces/v1/traces`.

///|
fn path_and_suffix(endpoint : String) -> (String, String) {
  let mut cut = endpoint.length()
  match endpoint.find("?") {
    Some(index) => cut = index
    None => ()
  }
  match endpoint.find("#") {
    Some(index) => if index < cut { cut = index }
    None => ()
  }
  (endpoint[:cut].to_owned(), endpoint[cut:].to_owned())
}

// Index just past the authority introducer of an absolute or network-path
// URL (`scheme://` or `//`), or `None` when the text has no recognizable
// authority.

///|
fn url_authority_start(url : String) -> Int32? {
  if url.has_prefix("//") {
    Some(2)
  } else {
    match scheme_colon_index(url) {
      Some(colon) => Some(colon + 3)
      None => None
    }
  }
}

// The path component of an absolute or network-path URL. The authority must
// not be mistaken for the path: `http://v1/traces` has path `/traces`, not
// `/v1/traces`. A URL without a recognizable authority is returned unchanged.

///|
fn url_path_component(url : String) -> String {
  match url_authority_start(url) {
    Some(start) => {
      let rest = url[start:]
      match rest.find("/") {
        Some(slash) => rest[slash:].to_owned()
        None => ""
      }
    }
    None => url
  }
}

// Strip trailing `/` from the path component only, preserving the scheme and
// authority prefix. For example `http://host//` becomes `http://host`, while a
// relative `/base//` becomes `/base`.

///|
fn trim_path_trailing_slashes(url : String) -> String {
  match url_authority_start(url) {
    Some(start) => {
      let rest = url[start:]
      match rest.find("/") {
        Some(slash) => {
          let path_start = start + slash
          url[:path_start].to_owned() +
          url[path_start:].trim_end(chars="/").to_owned()
        }
        None => url
      }
    }
    None => url.trim_end(chars="/").to_owned()
  }
}

// Add the root path to an absolute URL whose authority has no path part. The
// OTLP/HTTP specification requires per-signal endpoints without a path to be
// sent to `/`; the query and fragment components are preserved.

///|
fn with_root_path(url : String) -> String {
  let (path, suffix) = path_and_suffix(url)
  // A network-path reference (`//host:4318`) also has an authority but no
  // path. Add the root path for it, just like an absolute URL.
  match url_authority_start(path) {
    Some(start) => {
      let after_authority = path[start:]
      if after_authority.find("/") is None {
        path + "/" + suffix
      } else {
        url
      }
    }
    None => url
  }
}

// Whether `c` may start a URI scheme (`ALPHA`).

///|
fn is_scheme_start_char(code : Int32) -> Bool {
  (code >= 0x41 && code <= 0x5A) || (code >= 0x61 && code <= 0x7A)
}

// Whether `c` may continue a URI scheme (`ALPHA / DIGIT / "+" / "-" / "."`).

///|
fn is_scheme_char(code : Int32) -> Bool {
  is_scheme_start_char(code) ||
  (code >= 0x30 && code <= 0x39) ||
  code == 0x2B ||
  code == 0x2D ||
  code == 0x2E
}

// Index of the `:` in a valid `scheme://` prefix, or `None` when the URL does
// not start with an absolute URI scheme.

///|
fn scheme_colon_index(url : String) -> Int32? {
  let len = url.length()
  if len == 0 || !is_scheme_start_char(url.unsafe_get(0).to_int()) {
    return None
  }
  let mut i = 1
  while i < len {
    let code = url.unsafe_get(i).to_int()
    if code == 0x3A {
      if i + 2 < len &&
        url.unsafe_get(i + 1).to_int() == 0x2F &&
        url.unsafe_get(i + 2).to_int() == 0x2F {
        return Some(i)
      }
      return None
    }
    if !is_scheme_char(code) {
      return None
    }
    i = i + 1
  }
  None
}

// The authority of a URL ends at the first `/` (path), `?` (query) or `#`
// (fragment), or at the end of the string.

///|
fn url_authority_end(text : StringView) -> Int32 {
  let len = text.length()
  let mut i = 0
  while i < len {
    let c = text.unsafe_get(i).unsafe_to_char()
    if c == '/' || c == '?' || c == '#' {
      return i
    }
    i = i + 1
  }
  len
}

///|
fn url_authority_has_empty_port(authority : StringView) -> Bool {
  let host_port = match authority.rev_find("@") {
    Some(index) => authority[index + 1:]
    None => authority
  }
  if host_port.has_prefix("[") {
    match host_port.find("]") {
      Some(close) => {
        let rest = host_port[close + 1:]
        rest.length() == 1 && rest.unsafe_get(0).unsafe_to_char() == ':'
      }
      None => false
    }
  } else {
    match host_port.find(":") {
      Some(colon) => colon + 1 == host_port.length()
      None => false
    }
  }
}

// The async HTTP transport treats a trailing colon as part of the hostname,
// so remove an RFC 3986 empty port (which denotes the scheme default) before
// handing the URL over. Other schemes are left untouched so their existing
// transport errors do not change.

///|
fn strip_empty_port(url : String) -> String {
  let colon = match scheme_colon_index(url) {
    Some(value) => value
    None => return url
  }
  let scheme = url[:colon].to_lower()
  if scheme != "http" && scheme != "https" {
    return url
  }
  let authority_start = colon + 3
  let rest = url[authority_start:]
  let authority_end = url_authority_end(rest)
  let authority = rest[:authority_end]
  if !url_authority_has_empty_port(authority) {
    return url
  }
  let sb = StringBuilder(capacity=url.length())
  sb.write_stringview(url[:authority_start])
  sb.write_stringview(authority[:authority.length() - 1])
  sb.write_stringview(rest[authority_end:])
  sb.to_string()
}

// The URL actually handed to the HTTP transport. `traces_url` intentionally
// preserves fragments for display and configuration inspection, but a
// fragment is never part of an HTTP request target. A network-path reference
// is resolved against the default OTLP/HTTP scheme, the (case-insensitive)
// URI scheme is normalized to lower case, and an empty port is removed.
//
// This does not change `traces_url`, so callers inspecting the configuration
// still see the endpoint they supplied.

///|
pub fn OtlpHttpConfig::request_url(self : OtlpHttpConfig) -> String {
  let configured = self.traces_url()
  let without_fragment = match configured.find("#") {
    Some(index) => configured[:index].to_owned()
    None => configured
  }
  let with_scheme = if without_fragment.has_prefix("//") &&
    without_fragment.length() > 2 &&
    without_fragment.unsafe_get(2).unsafe_to_char() != '/' {
    "http:" + without_fragment
  } else {
    without_fragment
  }
  let normalized = match scheme_colon_index(with_scheme) {
    Some(colon) => {
      let scheme = with_scheme[:colon].to_owned()
      let lower = scheme.to_lower()
      if lower == scheme {
        with_scheme
      } else {
        lower + with_scheme[colon:].to_owned()
      }
    }
    None => with_scheme
  }
  strip_empty_port(normalized)
}

///|
pub fn OtlpHttpConfig::traces_url(self : OtlpHttpConfig) -> String {
  // A config built directly (rather than with `new` / `from_env`) may carry
  // untrimmed or blank strings. Treat surrounding whitespace as insignificant
  // and blank values like unset, so a direct config behaves like the same
  // values passed through the constructor.
  let traces_endpoint = match self.traces_endpoint {
    Some(full_url) => non_blank_trimmed(full_url)
    None => None
  }
  match traces_endpoint {
    Some(full_url) => with_root_path(full_url)
    None => {
      let endpoint = match non_blank_trimmed(self.endpoint) {
        Some(value) => value
        None => "http://localhost:4318"
      }
      let (path, suffix) = path_and_suffix(endpoint)
      let signal_path = url_path_component(path)
      // Ignore extra trailing slashes when deciding whether the base endpoint
      // already ends in the signal path. Treating `/v1/traces//` as a base
      // path would append the signal path a second time.
      if signal_path.trim_end(chars="/").has_suffix("/v1/traces") {
        endpoint
      } else if signal_path.has_suffix("/") {
        // Collapse a run of trailing slashes at the join so `/base//` becomes
        // `/base/v1/traces` instead of `/base//v1/traces`, without trimming
        // slashes that belong to the scheme's authority introducer.
        trim_path_trailing_slashes(path) + "/v1/traces" + suffix
      } else {
        path + "/v1/traces" + suffix
      }
    }
  }
}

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
    // The synchronous transport has no error channel, so a non-positive
    // status reports that the request could not reach the server.
    _ => status_code <= 0
  }
}

// Wait strategy invoked before retry attempt `attempt` (1-based). The
// synchronous exporter has no scheduler to yield to, so the default performs
// no wait. Callers that run inside an event loop can inject a cooperative
// wait (for example `@async.sleep`).

///|
pub type RetryWait = (Int32) -> Unit

// An exporter that sends spans in OTLP/HTTP protobuf format.

///|
pub struct OtlpHttpExporter {
  config : OtlpHttpConfig
  transport : Transport
  // The trace endpoint URL derived from the config strings.
  url : String
  // Request headers (configured headers plus `content-type`).
  headers : Map[String, String]
  retry_wait : RetryWait
  max_request_size : Int32
  max_response_size : Int32
  mut shutdown_called : Bool
}

// Create an exporter with an injected transport function and an optional wait
// strategy used between retries.

///|
pub fn OtlpHttpExporter::new(
  config : OtlpHttpConfig,
  transport : Transport,
  retry_wait? : RetryWait,
  max_request_size? : Int32,
  max_response_size? : Int32,
) -> OtlpHttpExporter {
  // Snapshot the header map so that mutating the caller's config (or a map it
  // shares with the config) after construction cannot change the exporter's
  // configuration or the headers of a later export.
  let config = { ..config, headers: config.headers.copy(), }
  {
    config,
    transport,
    url: config.request_url(),
    headers: exporter_headers(config),
    retry_wait: retry_wait.unwrap_or(fn(_attempt) { () }),
    max_request_size: normalize_size_limit(
      max_request_size,
      OTLP_DEFAULT_MAX_REQUEST_SIZE,
    ),
    max_response_size: normalize_size_limit(
      max_response_size,
      OTLP_DEFAULT_MAX_RESPONSE_SIZE,
    ),
    shutdown_called: false,
  }
}

// The exporter configuration, as an isolated copy: mutating the returned
// header map cannot change the exporter or the headers of a later export.

///|
pub fn OtlpHttpExporter::config(self : OtlpHttpExporter) -> OtlpHttpConfig {
  { ..self.config, headers: self.config.headers.copy(), }
}

// Whether `shutdown` has been called. A shut-down exporter rejects further
// export attempts, as required by the OpenTelemetry exporter specification.

///|
pub fn OtlpHttpExporter::is_shutdown(self : OtlpHttpExporter) -> Bool {
  self.shutdown_called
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

// Whether the exporter supplies its own value for a header, so a configured
// spelling must not be forwarded. Body framing and response decompression
// belong to the transport; `content-type`, `accept` and `content-encoding`
// describe the request this exporter actually sends.

///|
fn is_exporter_managed_header(name : String) -> Bool {
  name == "content-type" ||
  name == "accept" ||
  name == "content-encoding" ||
  name == "content-length" ||
  name == "transfer-encoding" ||
  name == "accept-encoding"
}

///|
fn exporter_headers(config : OtlpHttpConfig) -> Map[String, String] {
  let headers = Map(
    [],
    capacity=map_capacity_for_entries(config.headers.length() + 3),
  )
  // Install the default `User-Agent` first: an explicitly configured one is
  // copied below and replaces it case-insensitively.
  set_header(headers, "user-agent", default_user_agent())
  for key, value in config.headers {
    // A config assembled directly from the public fields has not passed
    // through the constructor, so validate again before forwarding a header
    // to the transport.
    if !is_valid_http_header_name(key) || !is_valid_http_header_value(value) {
      continue
    }
    // HTTP header names are case-insensitive, so drop any configured spelling
    // of a header the exporter or transport owns before adding the protocol's
    // own values, and collapse differently-cased duplicates of other headers.
    // This exporter never compresses request bodies, so a configured
    // `Content-Encoding` would describe the body incorrectly.
    if !is_exporter_managed_header(key.to_lower()) {
      set_header(headers, key, value)
    }
  }
  let content_type = content_type_for_protocol(config.protocol)
  headers.set("content-type", content_type)
  // The OTLP/HTTP specification asks the client to announce the response
  // format it accepts; the collector answers with the same format.
  headers.set("accept", content_type)
  headers
}

// The exporter rejects every export once `shutdown` has been called, including
// exports that were already in flight and are resumed after a retry wait.

///|
fn shutdown_failure() -> @sdk.ExportResult {
  @sdk.ExportFailure("OTLP exporter is shut down")
}

// Encode and POST the given spans. Every 2xx response is successful and is
// never retried; only HTTP 200 carries an OTLP response body, which is decoded
// so that a `partial_success` payload is surfaced as an export failure.
// Retryable status codes are retried up to `max_retries` times.
// Unsupported protocols and the gzip compression setting are rejected at encode
// time; `http/json` bodies are encoded with the OTLP JSON mapping.

///|
pub fn OtlpHttpExporter::export_spans_http(
  self : OtlpHttpExporter,
  spans : Array[@sdk.SpanData],
) -> @sdk.ExportResult {
  if self.shutdown_called {
    return shutdown_failure()
  }
  if spans.length() == 0 {
    return @sdk.ExportSuccess
  }
  let protocol = effective_protocol(self.config.protocol)
  if !is_supported_protocol(protocol) {
    return @sdk.ExportFailure(
      "unsupported OTLP protocol: " + self.config.protocol,
    )
  }
  let compression = effective_compression(self.config.compression)
  if compression != "none" {
    return @sdk.ExportFailure(
      "unsupported OTLP compression: " + self.config.compression,
    )
  }
  let json = is_json_protocol(protocol)
  let body = if json {
    encode_trace_request_json(spans)
  } else {
    encode_trace_request(spans)
  }
  // Every span in the batch was skipped because its live IDs were malformed.
  // There is nothing to send, so do not issue an empty ExportTraceServiceRequest.
  if body.length() == 0 {
    return @sdk.ExportSuccess
  }
  if body.length() > self.max_request_size {
    return request_size_limit_failure(self.max_request_size)
  }
  let url = self.url
  let headers = self.headers
  let max_retries = self.config.effective_max_retries()
  let mut attempt = 0
  let mut last_failure = ""
  while attempt <= max_retries {
    // The transport or retry wait may have shut the exporter down reentrantly;
    // a shut-down exporter must not send further attempts.
    if self.shutdown_called {
      return shutdown_failure()
    }
    if attempt > 0 {
      (self.retry_wait)(attempt)
      // The wait strategy may shut the exporter down reentrantly; do not send
      // another attempt after that.
      if self.shutdown_called {
        return shutdown_failure()
      }
    }
    // The transport receives its own copy: a client wrapper may normalize or
    // add headers, and that must not mutate the exporter's reusable snapshot
    // or the headers of later attempts.
    let response = (self.transport)(url, headers.copy(), body)
    if self.shutdown_called {
      return shutdown_failure()
    }
    if response.status_code == 200 {
      if response.body.length() > self.max_response_size {
        return response_size_limit_failure(self.max_response_size)
      }
      if json {
        return decode_export_response_json(
          response.body,
          max_size=self.max_response_size,
        )
      } else {
        return decode_export_response(
          response.body,
          max_size=self.max_response_size,
        )
      }
    }
    if is_success_status(response.status_code) {
      return @sdk.ExportSuccess
    }
    if response.body.length() > self.max_response_size {
      return response_size_limit_failure(self.max_response_size)
    }
    last_failure = "OTLP export failed with HTTP status " +
      response.status_code.to_string()
    if !is_retryable_status(response.status_code) {
      return @sdk.ExportFailure(last_failure)
    }
    attempt = attempt + 1
  }
  @sdk.ExportFailure(last_failure)
}

///|
pub impl @sdk.SpanExporter for OtlpHttpExporter with fn export_spans(
  self,
  spans,
) {
  self.export_spans_http(spans)
}

// Shut the exporter down. Idempotent; after this call `export_spans_http`
// returns an export failure without invoking the transport.

///|
pub impl @sdk.SpanExporter for OtlpHttpExporter with fn shutdown(self) {
  self.shutdown_called = true
}

///|
pub extend OtlpHttpExporter with @sdk.SpanExporter::{
  export_spans,
  export_span,
  shutdown,
}
