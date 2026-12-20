// First-class resource: the immutable set of attributes describing the entity
// that produces telemetry (service name, service version, deployment
// environment, ...). The provider attaches one resource to every span it
// creates, and the OTLP encoder emits it as the `ResourceSpans.resource`
// message.
//
// `Resource::from_env` implements the standard environment handling:
// `OTEL_RESOURCE_ATTRIBUTES` is parsed (keys and values are percent-decoded),
// the service name is resolved from the explicit argument, `OTEL_SERVICE_NAME`
// and the `service.name` attribute (blank values are skipped, in that order),
// and the `telemetry.sdk.*` attributes are added.

///|
pub struct Resource {
  attributes : Map[String, AttributeValue]
  schema_url : String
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

///|
fn hex_digit_value(c : Char) -> Int32 {
  let code = c.to_int()
  if code >= 0 && code < 128 {
    hex_value.unsafe_get(code)
  } else {
    -1
  }
}

// Whether a string view contains an unpaired UTF-16 surrogate.

///|
fn has_unpaired_surrogate(value : StringView) -> Bool {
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

// Encode a string view as UTF-8, replacing unpaired UTF-16 surrogates with
// U+FFFD so that invalid strings cannot abort percent-decoding.

///|
fn encode_utf8_lossy(value : StringView) -> Bytes {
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

// Decode the `%XX` sequences used by `OTEL_RESOURCE_ATTRIBUTES` values.
// Invalid sequences are kept verbatim.

///|
fn decode_percent(value : StringView) -> String {
  if value.find("%") is None {
    if !has_unpaired_surrogate(value) {
      return value.to_owned()
    }
    return @utf8.decode_lossy(encode_utf8_lossy(value).exact_view())
  }
  let len = value.length()
  let bytes : Array[Byte] = Array(capacity=len)
  let mut i = 0
  while i < len {
    let c = value.unsafe_get(i).unsafe_to_char()
    if c == '%' && i + 2 < len {
      let hi = hex_digit_value(value.unsafe_get(i + 1).unsafe_to_char())
      let lo = hex_digit_value(value.unsafe_get(i + 2).unsafe_to_char())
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

// Parse the `key=value,key2=value2` format of `OTEL_RESOURCE_ATTRIBUTES`.
// Both keys and values are percent-decoded, as required by the specification.

///|
fn parse_resource_attributes(
  value : String,
  resource : Map[String, AttributeValue],
) -> Unit {
  for pair in value.split(",") {
    match pair.trim().split_once("=") {
      Some((key, raw_value)) => {
        let name = decode_percent(key.trim())
        if name != "" {
          resource.set(name, StringValue(decode_percent(raw_value.trim())))
        }
      }
      None => ()
    }
  }
}

// Whether `value` contains non-whitespace text.

///|
fn is_non_blank(value : String) -> Bool {
  value.trim() != ""
}

// Resolve the service name from the explicit argument, `OTEL_SERVICE_NAME`
// and the `service.name` resource attribute, in that order. Blank values are
// treated as unset, as required by the OpenTelemetry specification.

///|
fn resolve_service_name(
  service_name : String?,
  resource : Map[String, AttributeValue],
) -> String {
  match service_name {
    Some(value) => if is_non_blank(value) { return value }
    None => ()
  }
  match @env.get_env_var("OTEL_SERVICE_NAME") {
    Some(value) => if is_non_blank(value) { return value }
    None => ()
  }
  match resource.get(SERVICE_NAME) {
    Some(StringValue(existing)) => if is_non_blank(existing) { return existing }
    _ => ()
  }
  "unknown_service"
}

// Copy an attribute map so that a `Resource` owns its attributes and callers
// cannot mutate provider state through a shared map.

///|
fn copy_attributes_with_capacity(
  values : Map[String, AttributeValue],
  capacity : Int32,
) -> Map[String, AttributeValue] {
  let out : Map[String, AttributeValue] = Map([], capacity~)
  for key, value in values {
    // The OpenTelemetry data model requires non-empty attribute keys; a
    // resource must never expose an attribute the exporters cannot represent.
    if key != "" {
      out.set(key, copy_attribute_value(value))
    }
  }
  out
}

///|
fn copy_attributes(
  values : Map[String, AttributeValue],
) -> Map[String, AttributeValue] {
  copy_attributes_with_capacity(
    values,
    map_capacity_for_entries(values.length()),
  )
}

// An empty resource, carrying no attributes.

///|
pub fn Resource::empty() -> Resource {
  { attributes: Map([], capacity=1), schema_url: "", }
}

// Create a resource from an attribute map. The map is copied and entries with
// an empty key are dropped, since the OpenTelemetry data model requires
// non-empty attribute keys. `schema_url` optionally identifies the semantic
// conventions the attributes conform to; it is exported as the OTLP
// `ResourceSpans.schema_url` field.

///|
pub fn Resource::new(
  attributes? : Map[String, AttributeValue],
  schema_url? : String,
) -> Resource {
  let schema_url = schema_url.unwrap_or("")
  match attributes {
    Some(values) => { attributes: copy_attributes(values), schema_url, }
    None => { attributes: Map([], capacity=1), schema_url, }
  }
}

// The schema URL of this resource, or an empty string when none was set.

///|
pub fn Resource::schema_url(self : Resource) -> String {
  self.schema_url
}

// Derive a resource with the given schema URL. The original is unchanged.

///|
pub fn Resource::with_schema_url(
  self : Resource,
  schema_url : String,
) -> Resource {
  { attributes: self.attributes, schema_url, }
}

// The attribute map of this resource, as a fresh copy.

///|
pub fn Resource::attributes(self : Resource) -> Map[String, AttributeValue] {
  copy_attributes(self.attributes)
}

// A snapshot of this resource for a span. The attribute map is shared, not
// copied; callers must not mutate it.

///|
fn Resource::snapshot(self : Resource) -> ResourceAttributes {
  { shared: self.attributes, schema_url: self.schema_url, own: None, }
}

// The value of `key`, or None when the resource does not carry it.

///|
pub fn Resource::get(self : Resource, key : String) -> AttributeValue? {
  match self.attributes.get(key) {
    Some(value) => Some(copy_attribute_value(value))
    None => None
  }
}

// Number of attributes in this resource.

///|
pub fn Resource::length(self : Resource) -> Int32 {
  self.attributes.length()
}

// Whether the resource carries no attributes.

///|
pub fn Resource::is_empty(self : Resource) -> Bool {
  self.attributes.length() == 0
}

// Derive a resource with `key` set to `value`. The original is unchanged;
// an existing value of `key` is replaced. An empty key is ignored and leaves
// the resource unchanged.

///|
pub fn Resource::with_attribute(
  self : Resource,
  key : String,
  value : AttributeValue,
) -> Resource {
  if key == "" {
    return self
  }
  let attributes = copy_attributes_with_capacity(
    self.attributes,
    map_capacity_for_entries(self.attributes.length() + 1),
  )
  attributes.set(key, copy_attribute_value(value))
  { attributes, schema_url: self.schema_url, }
}

// Merge `other` into this resource. Values from `other` win over values of
// this resource; neither input is modified. The schema URL follows the
// OpenTelemetry merge rules: an empty side defers to the other side, equal
// URLs are preserved, and conflicting non-empty URLs clear the result because
// no single schema describes the merged attributes.

///|
pub fn Resource::merge(self : Resource, other : Resource) -> Resource {
  let attributes = copy_attributes_with_capacity(
    self.attributes,
    map_capacity_for_entries(
      self.attributes.length() + other.attributes.length(),
    ),
  )
  for key, value in other.attributes {
    if key != "" {
      attributes.set(key, copy_attribute_value(value))
    }
  }
  let schema_url = if self.schema_url == "" {
    other.schema_url
  } else if other.schema_url == "" {
    self.schema_url
  } else if self.schema_url == other.schema_url {
    self.schema_url
  } else {
    ""
  }
  { attributes, schema_url, }
}

// The `service.name` of this resource, or `unknown_service` when it is
// missing or blank.

///|
pub fn Resource::service_name(self : Resource) -> String {
  match self.attributes.get(SERVICE_NAME) {
    Some(StringValue(name)) =>
      if is_non_blank(name) {
        name
      } else {
        "unknown_service"
      }
    _ => "unknown_service"
  }
}

// A copy-on-write attribute map used for the resource carried by span
// snapshots. Every snapshot of a provider shares the provider's immutable
// resource map; the first `set` copies the outer map so that mutating one
// snapshot can never change the provider or any other span.

///|
pub struct ResourceAttributes {
  shared : Map[String, AttributeValue]
  schema_url : String
  mut own : Map[String, AttributeValue]?
}

// Wrap an attribute map as a resource snapshot. The map is shared and not
// copied; the caller must not mutate it after handing it over (the SDK only
// hands over the provider's private resource map). An empty attribute key is
// invalid, so a map containing one is copied without that entry.
// `schema_url` optionally identifies the semantic conventions the attributes
// conform to.

///|
pub fn ResourceAttributes::new(
  attributes : Map[String, AttributeValue],
  schema_url? : String,
) -> ResourceAttributes {
  let schema_url = schema_url.unwrap_or("")
  // Share the map in the common case. Only an invalid empty key forces a
  // filtered copy, so creating a snapshot stays O(1) for SDK-built resources.
  if attributes.contains("") {
    { shared: copy_attributes(attributes), schema_url, own: None, }
  } else {
    { shared: attributes, schema_url, own: None, }
  }
}

// The schema URL of this resource snapshot, or an empty string when none was
// set.

///|
pub fn ResourceAttributes::schema_url(self : ResourceAttributes) -> String {
  self.schema_url
}

// The map backing this snapshot, shared with the SDK itself. Callers inside
// the SDK may use it for read-only access; it must never be exposed publicly
// because it may be the provider's shared resource map.

///|
fn ResourceAttributes::raw_map(
  self : ResourceAttributes,
) -> Map[String, AttributeValue] {
  match self.own {
    Some(map) => map
    None => self.shared
  }
}

// A deep copy of the attributes backing this snapshot. Mutating the result
// (including the payload of an array-valued attribute) cannot change the
// provider, another span, or this snapshot.

///|
pub fn ResourceAttributes::as_map(
  self : ResourceAttributes,
) -> Map[String, AttributeValue] {
  copy_attributes(self.raw_map())
}

// The value stored under `key`, if any.

///|
pub fn ResourceAttributes::get(
  self : ResourceAttributes,
  key : String,
) -> AttributeValue? {
  match self.raw_map().get(key) {
    Some(value) => Some(copy_attribute_value(value))
    None => None
  }
}

// Store `value` under `key`. The first write copies the shared map, so a
// snapshot can be mutated without affecting the provider or other spans. An
// empty key is invalid and leaves the snapshot unchanged.

///|
pub fn ResourceAttributes::set(
  self : ResourceAttributes,
  key : String,
  value : AttributeValue,
) -> Unit {
  if key == "" {
    // Non-empty keys are required by the OpenTelemetry attribute data model.
    return
  }
  let map = match self.own {
    Some(map) => map
    None => {
      let copied = copy_attributes_with_capacity(
        self.shared,
        map_capacity_for_entries(self.shared.length() + 1),
      )
      self.own = Some(copied)
      copied
    }
  }
  map.set(key, copy_attribute_value(value))
}

// Number of attributes in this snapshot.

///|
pub fn ResourceAttributes::length(self : ResourceAttributes) -> Int32 {
  self.raw_map().length()
}

// Whether this snapshot carries no attributes.

///|
pub fn ResourceAttributes::is_empty(self : ResourceAttributes) -> Bool {
  self.raw_map().length() == 0
}

// Iterate the attributes of this snapshot in insertion order.

///|
pub fn ResourceAttributes::iter(
  self : ResourceAttributes,
) -> Iter[(String, AttributeValue)] {
  self
  .raw_map()
  .iter()
  .map(fn(entry) {
    let (key, value) = entry
    (key, copy_attribute_value(value))
  })
}

///|
pub fn ResourceAttributes::iter2(
  self : ResourceAttributes,
) -> Iter2[String, AttributeValue] {
  let entries = self.raw_map().iter()
  Iter2(
    Iter(fn() {
      match entries.next() {
        Some((key, value)) => Some((key, copy_attribute_value(value)))
        None => None
      }
    }),
  )
}

// Whether this snapshot stores a value under `key`.

///|
pub fn ResourceAttributes::contains(
  self : ResourceAttributes,
  key : String,
) -> Bool {
  self.raw_map().contains(key)
}

// The value under `key`, or `default` when it is absent.

///|
pub fn ResourceAttributes::get_or_default(
  self : ResourceAttributes,
  key : String,
  default : AttributeValue,
) -> AttributeValue {
  match self.raw_map().get(key) {
    Some(value) => copy_attribute_value(value)
    None => copy_attribute_value(default)
  }
}

// Remove `key` from this snapshot, copying the shared map first when needed.

///|
pub fn ResourceAttributes::remove(
  self : ResourceAttributes,
  key : String,
) -> Unit {
  match self.own {
    Some(map) => map.remove(key)
    None =>
      if self.shared.contains(key) {
        let copied : Map[String, AttributeValue] = copy_attributes(self.shared)
        copied.remove(key)
        self.own = Some(copied)
      }
  }
}

// Remove every attribute from this snapshot.

///|
pub fn ResourceAttributes::clear(self : ResourceAttributes) -> Unit {
  if self.raw_map().length() > 0 {
    self.own = Some(Map([]))
  }
}

// A copy of this snapshot whose mutations are independent.

///|
pub fn ResourceAttributes::copy(
  self : ResourceAttributes,
) -> ResourceAttributes {
  {
    shared: copy_attributes(self.raw_map()),
    schema_url: self.schema_url,
    own: None,
  }
}

// Iterators over the snapshot's keys and values, and its pairs as an array.

///|
pub fn ResourceAttributes::keys(self : ResourceAttributes) -> Iter[String] {
  self.raw_map().keys()
}

///|
pub fn ResourceAttributes::values(
  self : ResourceAttributes,
) -> Iter[AttributeValue] {
  self.raw_map().values().map(fn(value) { copy_attribute_value(value) })
}

///|
pub fn ResourceAttributes::to_array(
  self : ResourceAttributes,
) -> Array[(String, AttributeValue)] {
  let entries = self.raw_map().to_array()
  for i, entry in entries {
    let (key, value) = entry
    entries[i] = (key, copy_attribute_value(value))
  }
  entries
}

// Build the resource from the standard environment variables:
//
// - `OTEL_RESOURCE_ATTRIBUTES` (percent-decoded `key=value` pairs)
// - `OTEL_SERVICE_NAME`, used when `service_name` is absent or blank
// - `service.name` from `OTEL_RESOURCE_ATTRIBUTES`, used last (a blank value
//   falls back to `unknown_service`)
//
// The `telemetry.sdk.name`, `telemetry.sdk.language` and
// `telemetry.sdk.version` attributes are always added and take precedence
// over same-named values from the environment.

///|
pub fn Resource::from_env(service_name? : String) -> Resource {
  let attributes : Map[String, AttributeValue] = Map([])
  match @env.get_env_var("OTEL_RESOURCE_ATTRIBUTES") {
    Some(value) => parse_resource_attributes(value, attributes)
    None => ()
  }
  let name = resolve_service_name(service_name, attributes)
  attributes.set(SERVICE_NAME, StringValue(name))
  attributes.set(TELEMETRY_SDK_NAME, StringValue("opentelemetry"))
  attributes.set(TELEMETRY_SDK_LANGUAGE, StringValue("moonbit"))
  attributes.set(TELEMETRY_SDK_VERSION, StringValue(SDK_VERSION))
  { attributes, schema_url: "", }
}

// A source of resource attributes.
//
// A detector contributes the attributes it knows about. The OpenTelemetry SDK
// merges the detected resources in the order the detectors are given, so that
// a later detector overrides the attributes of an earlier one.

///|
pub(open) trait ResourceDetector {
  fn detect(Self) -> Resource
}

// Detect the resources of `detectors` and merge them in order: the
// attributes of a later detector override the ones of an earlier detector.
// An empty list of detectors yields an empty resource.

///|
pub fn Resource::detect(detectors : Array[&ResourceDetector]) -> Resource {
  let mut resource = Resource::empty()
  for detector in detectors {
    resource = resource.merge(detector.detect())
  }
  resource
}
