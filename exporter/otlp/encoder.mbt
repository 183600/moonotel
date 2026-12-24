// Encodes SDK SpanData into an OTLP `ExportTraceServiceRequest` protobuf
// message (opentelemetry-proto v1 trace service).

// Bits 0-7 of the OTLP `flags` field hold the W3C trace flags. Bits 8 and 9
// carry the OTLP remote-context state for links whose SpanContext was received
// from a remote peer and for a span's parent; the remaining bits are reserved.
// A runtime SpanContext may carry a wider `Int32` value, so the encoders keep
// only the documented trace-flag byte before adding the remote state.

///|
fn otlp_flags(trace_flags : Int32) -> Int32 {
  trace_flags & 0xFF
}

///|
const OTLP_FLAGS_CONTEXT_HAS_IS_REMOTE : Int32 = 0x100

///|
const OTLP_FLAGS_CONTEXT_IS_REMOTE : Int32 = 0x200

///|
fn otlp_remote_context_flags(trace_flags : Int32, is_remote : Bool) -> Int32 {
  let flags = otlp_flags(trace_flags) | OTLP_FLAGS_CONTEXT_HAS_IS_REMOTE
  if is_remote {
    flags | OTLP_FLAGS_CONTEXT_IS_REMOTE
  } else {
    flags
  }
}

///|
fn otlp_link_flags(context : @api.SpanContext) -> Int32 {
  otlp_remote_context_flags(context.trace_flags(), context.is_remote())
}

// Span flags bits 8-9 describe whether the span's parent came from a remote
// peer. `None` leaves the state unknown; a known local parent (including a
// root span) sets the "known" bit, and a remote parent sets both the "known"
// and "is remote" bits.

///|
fn otlp_span_flags(data : @sdk.SpanData) -> Int32 {
  match data.parent_is_remote {
    Some(is_remote) =>
      otlp_remote_context_flags(data.span_context.trace_flags(), is_remote)
    None => otlp_flags(data.span_context.trace_flags())
  }
}

// Encode one typed array element into its `AnyValue` form (field 5 of the
// enclosing `AnyValue` holds the repeated elements).

///|
fn encode_string_array(writer : ProtoWriter, items : Array[String]) -> Unit {
  let len_pos = writer.begin_message(5)
  for item in items {
    let element_pos = writer.begin_message(1)
    writer.write_string_field(1, item)
    writer.end_message(element_pos)
  }
  writer.end_message(len_pos)
}

///|
fn encode_bool_array(writer : ProtoWriter, items : Array[Bool]) -> Unit {
  let len_pos = writer.begin_message(5)
  for item in items {
    let element_pos = writer.begin_message(1)
    writer.write_bool_field(2, item)
    writer.end_message(element_pos)
  }
  writer.end_message(len_pos)
}

///|
fn encode_int_array(writer : ProtoWriter, items : Array[Int64]) -> Unit {
  let len_pos = writer.begin_message(5)
  for item in items {
    let element_pos = writer.begin_message(1)
    writer.write_varint_field(3, item.reinterpret_as_uint64())
    writer.end_message(element_pos)
  }
  writer.end_message(len_pos)
}

///|
fn encode_double_array(writer : ProtoWriter, items : Array[Double]) -> Unit {
  let len_pos = writer.begin_message(5)
  for item in items {
    let element_pos = writer.begin_message(1)
    writer.write_double_field(4, item)
    writer.end_message(element_pos)
  }
  writer.end_message(len_pos)
}

///|
fn encode_any_value(writer : ProtoWriter, value : @sdk.AttributeValue) -> Unit {
  match value {
    @sdk.StringValue(text) => writer.write_string_field(1, text)
    @sdk.BoolValue(flag) => writer.write_bool_field(2, flag)
    @sdk.IntValue(number) =>
      writer.write_varint_field(3, number.reinterpret_as_uint64())
    @sdk.DoubleValue(number) => writer.write_double_field(4, number)
    @sdk.StringArrayValue(items) => encode_string_array(writer, items)
    @sdk.BoolArrayValue(items) => encode_bool_array(writer, items)
    @sdk.IntArrayValue(items) => encode_int_array(writer, items)
    @sdk.DoubleArrayValue(items) => encode_double_array(writer, items)
  }
}

// Number of bytes a varint takes on the wire.

///|
fn varint_size(value : UInt64) -> Int32 {
  if value < 0x80 {
    1
  } else if value < 0x4000 {
    2
  } else if value < 0x200000 {
    3
  } else if value < 0x10000000 {
    4
  } else if value < 0x800000000 {
    5
  } else if value < 0x40000000000 {
    6
  } else if value < 0x2000000000000 {
    7
  } else if value < 0x100000000000000 {
    8
  } else if value < 0x8000000000000000 {
    9
  } else {
    10
  }
}

// Append the KeyValue and AnyValue headers for an attribute whose encoded
// AnyValue payload is `any_size` bytes, reserving room for the whole
// attribute (key and payload included). `key_len` is the key length in code
// units; it equals the byte length when the key is ASCII.

///|
fn write_scalar_attribute_header(
  writer : ProtoWriter,
  field : Int32,
  key_len : Int32,
  any_size : Int32,
) -> Unit {
  if field < 16 && key_len < 0x80 && any_size < 0x80 {
    let kv_size = key_len + any_size + 4
    if kv_size < 0x80 {
      let total = kv_size + 2
      if writer.len + total > writer.buf.length() {
        writer.reserve(total)
      }
      writer.buf.unsafe_write_uint32_le(
        writer.len,
        ((field << 3) | 2).reinterpret_as_uint() |
        (kv_size.reinterpret_as_uint() << 8) |
        ((0x0A : UInt32) << 16) |
        (key_len.reinterpret_as_uint() << 24),
      )
      writer.len = writer.len + 4
      return
    }
  }
  let key_size = 1 + varint_size(key_len.to_uint64()) + key_len
  let kv_size = key_size + 1 + varint_size(any_size.to_uint64()) + any_size
  let tag = (field.reinterpret_as_uint() << 3) | 2U
  let total = varint_size(tag.to_uint64()) +
    varint_size(kv_size.to_uint64()) +
    kv_size
  if writer.len + total > writer.buf.length() {
    writer.reserve(total)
  }
  writer.write_tag(field, 2)
  writer.write_varint(kv_size.to_uint64())
  writer.write_tag(1, 2)
  writer.write_varint(key_len.to_uint64())
}

// Encode one scalar attribute directly into `writer`. Strings are assumed to
// be ASCII (one byte per code unit); when a non-ASCII code unit shows up the
// partial write is rolled back and false is returned so the caller can use
// the generic path.

///|
fn try_encode_scalar_attribute(
  writer : ProtoWriter,
  field : Int32,
  key : String,
  value : @sdk.AttributeValue,
) -> Bool {
  let key_len = key.length()
  let mark = writer.len
  match value {
    @sdk.StringValue(text) => {
      let value_len = text.length()
      let any_size = 1 + varint_size(value_len.to_uint64()) + value_len
      write_scalar_attribute_header(writer, field, key_len, any_size)
      if !writer.try_write_ascii_raw(key) {
        writer.len = mark
        return false
      }
      if any_size < 0x80 {
        writer.buf.unsafe_write_uint32_le(
          writer.len,
          (0x12 : UInt32) |
          (any_size.reinterpret_as_uint() << 8) |
          ((0x0A : UInt32) << 16) |
          (value_len.reinterpret_as_uint() << 24),
        )
        writer.len = writer.len + 4
      } else {
        writer.write_tag(2, 2)
        writer.write_varint(any_size.to_uint64())
        writer.write_tag(1, 2)
        writer.write_varint(value_len.to_uint64())
      }
      if !writer.try_write_ascii_raw(text) {
        writer.len = mark
        return false
      }
      true
    }
    @sdk.BoolValue(flag) => {
      write_scalar_attribute_header(writer, field, key_len, 2)
      if !writer.try_write_ascii_raw(key) {
        writer.len = mark
        return false
      }
      writer.buf.unsafe_write_uint32_le(
        writer.len,
        (0x12 : UInt32) |
        (0x02U << 8) |
        ((0x10 : UInt32) << 16) |
        ((if flag { 0x01U } else { 0x00U }) << 24),
      )
      writer.len = writer.len + 4
      true
    }
    @sdk.IntValue(number) => {
      let bits = number.reinterpret_as_uint64()
      let any_size = 1 + varint_size(bits)
      write_scalar_attribute_header(writer, field, key_len, any_size)
      if !writer.try_write_ascii_raw(key) {
        writer.len = mark
        return false
      }
      if bits < 0x80 {
        writer.buf.unsafe_write_uint32_le(
          writer.len,
          (0x12 : UInt32) |
          (0x02U << 8) |
          ((0x18 : UInt32) << 16) |
          (bits.to_uint() << 24),
        )
        writer.len = writer.len + 4
      } else {
        writer.write_tag(2, 2)
        writer.write_varint(any_size.to_uint64())
        writer.write_varint_field(3, bits)
      }
      true
    }
    @sdk.DoubleValue(number) => {
      write_scalar_attribute_header(writer, field, key_len, 9)
      if !writer.try_write_ascii_raw(key) {
        writer.len = mark
        return false
      }
      writer.buf.unsafe_write_uint32_le(
        writer.len,
        (0x12 : UInt32) | (0x09U << 8) | ((0x21 : UInt32) << 16),
      )
      writer.buf.unsafe_write_uint64_le(
        writer.len + 3,
        number.reinterpret_as_uint64(),
      )
      writer.len = writer.len + 11
      true
    }
    _ => false
  }
}

///|
fn encode_attributes(
  writer : ProtoWriter,
  field : Int32,
  attributes : Map[String, @sdk.AttributeValue],
) -> Unit {
  if attributes.length() == 0 {
    return
  }
  // Iterate the attributes in insertion order. Empty keys are invalid in the
  // OpenTelemetry data model and are omitted even when a caller constructs
  // `SpanData` manually.
  for key, value in attributes {
    if key == "" {
      continue
    }
    if !try_encode_scalar_attribute(writer, field, key, value) {
      let len_pos = writer.begin_message(field)
      writer.write_string_field(1, key)
      let any_value = writer.take_scratch()
      encode_any_value(any_value, value)
      writer.append_message(2, any_value)
      writer.end_message(len_pos)
    }
  }
}

///|
fn encode_resource(
  writer : ProtoWriter,
  resource : Map[String, @sdk.AttributeValue],
) -> Unit {
  let resource_writer = writer.take_scratch()
  encode_attributes(resource_writer, 1, resource)
  writer.append_message(1, resource_writer)
}

///|
fn encode_scope(
  writer : ProtoWriter,
  name : String,
  version : String,
  attributes : Map[String, @sdk.AttributeValue],
) -> Unit {
  let scope = writer.take_scratch()
  scope.write_string_field(1, name)
  if version != "" {
    scope.write_string_field(2, version)
  }
  encode_attributes(scope, 3, attributes)
  writer.append_message(1, scope)
}

///|
fn encode_event(writer : ProtoWriter, event : @sdk.SpanEvent) -> Unit {
  let len_pos = writer.begin_message(11)
  writer.write_fixed64_field(1, event.time_unix_nano.reinterpret_as_uint64())
  writer.write_string_field(2, event.name)
  encode_attributes(writer, 3, event.attributes)
  if event.dropped_attributes_count > 0 {
    writer.write_varint_field(4, event.dropped_attributes_count.to_uint64())
  }
  writer.end_message(len_pos)
}

///|
fn encode_link(writer : ProtoWriter, link : @sdk.SpanLink) -> Unit {
  let len_pos = writer.begin_message(13)
  // An invalid link still carries its attributes/tracestate, but its IDs are
  // not representable in OTLP and must not be written as a short byte string.
  if has_encodable_ids(link.span_context) {
    writer.write_bytes_from_int_array(1, link.span_context.trace_id_view())
    writer.write_bytes_from_int_array(2, link.span_context.span_id_view())
  }
  let tracestate = link.span_context.tracestate()
  if tracestate != "" {
    writer.write_string_field(3, tracestate)
  }
  encode_attributes(writer, 4, link.attributes)
  if link.dropped_attributes_count > 0 {
    writer.write_varint_field(5, link.dropped_attributes_count.to_uint64())
  }
  writer.write_fixed32_field(
    6,
    otlp_link_flags(link.span_context).reinterpret_as_uint(),
  )
  writer.end_message(len_pos)
}

///|
fn encode_status(writer : ProtoWriter, data : @sdk.SpanData) -> Unit {
  // The Trace API requires a status description to be ignored unless the
  // status is Error, so a manually built SpanData cannot leak one for Ok or
  // Unset.
  if data.status != @api.StatusCode::Unset {
    let len_pos = writer.begin_message(15)
    if data.status == @api.StatusCode::Error && data.status_description != "" {
      writer.write_string_field(2, data.status_description)
    }
    writer.write_varint_field(3, data.status.otlp_value().to_uint64())
    writer.end_message(len_pos)
  }
}

///|
fn encode_span_fields(span : ProtoWriter, data : @sdk.SpanData) -> Unit {
  span.write_bytes_from_int_array(1, data.span_context.trace_id_view())
  span.write_bytes_from_int_array(2, data.span_context.span_id_view())
  let tracestate = data.span_context.tracestate()
  if tracestate != "" {
    span.write_string_field(3, tracestate)
  }
  if has_encodable_parent_span_id(data.parent_span_id) {
    span.write_bytes_from_int_array(4, data.parent_span_id)
  }
  span.write_string_field(5, data.name)
  span.write_varint_field(6, data.kind.otlp_value().to_uint64())
  span.write_fixed64_field(7, data.start_time_unix_nano.reinterpret_as_uint64())
  span.write_fixed64_field(8, data.end_time_unix_nano.reinterpret_as_uint64())
  encode_attributes(span, 9, data.attributes)
  if data.dropped_attributes_count > 0 {
    span.write_varint_field(10, data.dropped_attributes_count.to_uint64())
  }
  for event in data.events {
    encode_event(span, event)
  }
  if data.dropped_events_count > 0 {
    span.write_varint_field(12, data.dropped_events_count.to_uint64())
  }
  for link in data.links {
    encode_link(span, link)
  }
  if data.dropped_links_count > 0 {
    span.write_varint_field(14, data.dropped_links_count.to_uint64())
  }
  encode_status(span, data)
  span.write_fixed32_field(16, otlp_span_flags(data).reinterpret_as_uint())
}

// Encode a span (field 2) into `writer`.

///|
fn encode_span_direct(writer : ProtoWriter, data : @sdk.SpanData) -> Unit {
  let len_pos = writer.begin_message(2)
  encode_span_fields(writer, data)
  writer.end_message(len_pos)
}

// Append the decimal digits of a non-negative integer.

///|
fn write_decimal(sb : StringBuilder, value : Int32) -> Unit {
  if value >= 10 {
    write_decimal(sb, value / 10)
  }
  sb.write_char((0x30 + value % 10).unsafe_to_char())
}

// Append a length prefix and the `:` delimiter that follows it.

///|
fn write_length_prefix(sb : StringBuilder, length : Int32) -> Unit {
  write_decimal(sb, length)
  sb.write_char(':')
}

// Append a string in the length-prefixed form used by canonical keys.

///|
fn write_length_prefixed(sb : StringBuilder, value : String) -> Unit {
  write_length_prefix(sb, value.length())
  sb.write_string(value)
}

///|
fn resource_key_value(sb : StringBuilder, value : @sdk.AttributeValue) -> Unit {
  match value {
    @sdk.StringValue(text) => {
      sb.write_char('s')
      write_length_prefixed(sb, text)
    }
    @sdk.BoolValue(flag) => sb.write_string(if flag { "b1" } else { "b0" })
    @sdk.IntValue(number) => {
      sb.write_char('i')
      sb.write_string(number.to_string())
      sb.write_char(';')
    }
    @sdk.DoubleValue(number) => {
      sb.write_char('d')
      sb.write_string(number.reinterpret_as_uint64().to_string())
      sb.write_char(';')
    }
    @sdk.StringArrayValue(items) => {
      sb.write_string("a")
      write_length_prefix(sb, items.length())
      for item in items {
        write_length_prefixed(sb, item)
      }
    }
    @sdk.BoolArrayValue(items) => {
      sb.write_string("ab")
      write_length_prefix(sb, items.length())
      for item in items {
        sb.write_char(if item { '1' } else { '0' })
      }
    }
    @sdk.IntArrayValue(items) => {
      sb.write_string("ai")
      for item in items {
        sb.write_string(item.to_string())
        sb.write_char(';')
      }
    }
    @sdk.DoubleArrayValue(items) => {
      sb.write_string("ad")
      for item in items {
        sb.write_string(item.reinterpret_as_uint64().to_string())
        sb.write_char(';')
      }
    }
  }
}

// Canonical key for grouping spans that share a resource.

///|
fn resource_key(resource : Map[String, @sdk.AttributeValue]) -> String {
  let entries : Array[(String, @sdk.AttributeValue)] = []
  for key, value in resource {
    if key != "" {
      entries.push((key, value))
    }
  }
  entries.sort_by(fn(a, b) { a.0.compare(b.0) })
  let sb = StringBuilder()
  for entry in entries {
    let (key, value) = entry
    write_length_prefixed(sb, key)
    sb.write_char('=')
    resource_key_value(sb, value)
  }
  sb.to_string()
}

///|
fn double_bits_equal(left : Double, right : Double) -> Bool {
  left.reinterpret_as_uint64() == right.reinterpret_as_uint64()
}

///|
fn double_arrays_equal(left : Array[Double], right : Array[Double]) -> Bool {
  if left.length() != right.length() {
    return false
  }
  for i = 0; i < left.length(); i = i + 1 {
    if !double_bits_equal(left[i], right[i]) {
      return false
    }
  }
  true
}

///|
fn attribute_values_equal(
  left : @sdk.AttributeValue,
  right : @sdk.AttributeValue,
) -> Bool {
  match (left, right) {
    (@sdk.StringValue(a), @sdk.StringValue(b)) => a == b
    (@sdk.BoolValue(a), @sdk.BoolValue(b)) => a == b
    (@sdk.IntValue(a), @sdk.IntValue(b)) => a == b
    (@sdk.DoubleValue(a), @sdk.DoubleValue(b)) => double_bits_equal(a, b)
    (@sdk.StringArrayValue(a), @sdk.StringArrayValue(b)) => a == b
    (@sdk.BoolArrayValue(a), @sdk.BoolArrayValue(b)) => a == b
    (@sdk.IntArrayValue(a), @sdk.IntArrayValue(b)) => a == b
    (@sdk.DoubleArrayValue(a), @sdk.DoubleArrayValue(b)) =>
      double_arrays_equal(a, b)
    _ => false
  }
}

///|
fn resources_equal(
  left : Map[String, @sdk.AttributeValue],
  right : Map[String, @sdk.AttributeValue],
) -> Bool {
  let mut left_count = 0
  for key, value in left {
    if key == "" {
      continue
    }
    left_count = left_count + 1
    match right.get(key) {
      Some(other) => if !attribute_values_equal(value, other) { return false }
      None => return false
    }
  }
  let mut right_count = 0
  for key, _ in right {
    if key != "" {
      right_count = right_count + 1
    }
  }
  left_count == right_count
}

///|
priv struct ScopeGroup {
  scope_name : String
  scope_version : String
  scope_schema_url : String
  scope_attributes : Map[String, @sdk.AttributeValue]
  spans : Array[@sdk.SpanData]
  mut size_hint : Int32
}

///|
fn ScopeGroup::new(
  scope_name : String,
  scope_version : String,
  scope_schema_url : String,
  scope_attributes : Map[String, @sdk.AttributeValue],
  spans : Array[@sdk.SpanData],
  size_hint : Int32,
) -> ScopeGroup {
  {
    scope_name,
    scope_version,
    scope_schema_url,
    scope_attributes,
    spans,
    size_hint,
  }
}

///|
priv struct ResourceGroup {
  resource : Map[String, @sdk.AttributeValue]
  schema_url : String
  scopes : Array[ScopeGroup]
  mut size_hint : Int32
  // Index of the canonical scope identity into `scopes`, built when a group
  // with several interleaved scopes is looked up.
  mut scope_index : Map[String, Int32]?
}

///|
fn ResourceGroup::new(
  resource : Map[String, @sdk.AttributeValue],
  schema_url : String,
) -> ResourceGroup {
  { resource, schema_url, scopes: [], size_hint: 0, scope_index: None, }
}

// Whether every span shares the resource and scope of `first`, so the batch
// can be encoded as one resource/scope group.

///|
fn spans_share_one_group(
  spans : Array[@sdk.SpanData],
  first : @sdk.SpanData,
) -> Bool {
  let shared_resource = first.resource.as_map()
  let shared_schema_url = first.resource.schema_url()
  for i = 1; i < spans.length(); i = i + 1 {
    let data = spans[i]
    if data.resource.schema_url() != shared_schema_url ||
      !resources_equal(shared_resource, data.resource.as_map()) ||
      data.scope_name != first.scope_name ||
      data.scope_version != first.scope_version ||
      data.scope_schema_url != first.scope_schema_url ||
      !resources_equal(first.scope_attributes, data.scope_attributes) {
      return false
    }
  }
  true
}

// Find the scope group with the given identity inside a resource group. Scope
// groups are unique per resource group, so the first match is the only match.

///|
fn find_scope_group(
  group : ResourceGroup,
  scope_name : String,
  scope_version : String,
  scope_schema_url : String,
  scope_attributes : Map[String, @sdk.AttributeValue],
) -> ScopeGroup? {
  match group.scope_index {
    Some(index) =>
      match
        index.get(
          scope_group_key(
            scope_name, scope_version, scope_schema_url, scope_attributes,
          ),
        ) {
        Some(at) => Some(group.scopes[at])
        None => None
      }
    None =>
      // Use a linear scan for a group with at most one scope.
      if group.scopes.length() < 2 {
        let mut found : ScopeGroup? = None
        for scope in group.scopes {
          if scope.scope_name == scope_name &&
            scope.scope_version == scope_version &&
            scope.scope_schema_url == scope_schema_url &&
            resources_equal(scope.scope_attributes, scope_attributes) {
            found = Some(scope)
            break
          }
        }
        found
      } else {
        let index : Map[String, Int32] = Map([])
        let mut found : ScopeGroup? = None
        for at, scope in group.scopes {
          index.set(
            scope_group_key(
              scope.scope_name,
              scope.scope_version,
              scope.scope_schema_url,
              scope.scope_attributes,
            ),
            at,
          )
          if found is None &&
            scope.scope_name == scope_name &&
            scope.scope_version == scope_version &&
            scope.scope_schema_url == scope_schema_url &&
            resources_equal(scope.scope_attributes, scope_attributes) {
            found = Some(scope)
          }
        }
        group.scope_index = Some(index)
        found
      }
  }
}

// Canonical identity of an instrumentation scope. Length prefixes keep names,
// versions, schema URLs and attribute keys unambiguous, and the canonical
// attribute key ignores map insertion order.

///|
fn scope_group_key(
  name : String,
  version : String,
  schema_url : String,
  attributes : Map[String, @sdk.AttributeValue],
) -> String {
  let sb = StringBuilder()
  write_length_prefixed(sb, name)
  write_length_prefixed(sb, version)
  write_length_prefixed(sb, schema_url)
  write_length_prefixed(sb, resource_key(attributes))
  sb.to_string()
}

// Count-based estimate of the encoded attribute size. Values are not
// inspected.

///|
fn estimate_attributes_size(
  attributes : Map[String, @sdk.AttributeValue],
) -> Int32 {
  attributes.length() * 48
}

// Rough encoded size of one span, used to size the scratch buffers. Attribute
// values are approximated by their count; numeric and boolean arrays may still
// be over- or under-estimated slightly, which only affects the initial buffer
// capacity.

///|
fn estimate_span_size(data : @sdk.SpanData) -> Int32 {
  let mut size = 96 +
    data.name.length() +
    estimate_attributes_size(data.attributes)
  for event in data.events {
    size = size +
      64 +
      event.name.length() +
      estimate_attributes_size(event.attributes)
  }
  for link in data.links {
    size = size + 64 + estimate_attributes_size(link.attributes)
  }
  size
}

// Canonical key for grouping spans that share a resource and schema URL. The
// `s` prefix cannot collide with a plain resource key, which is either empty
// or starts with the decimal length of the first attribute key.

///|
fn resource_key_with_schema(
  resource : Map[String, @sdk.AttributeValue],
  schema_url : String,
) -> String {
  if schema_url == "" {
    return resource_key(resource)
  }
  let key = resource_key(resource)
  let sb = StringBuilder()
  sb.write_char('s')
  write_length_prefixed(sb, schema_url)
  write_length_prefixed(sb, key)
  sb.to_string()
}

// Canonical keys of resources already seen while grouping a batch, matched by
// value and schema URL.

///|
fn cached_resource_key(
  resource : Map[String, @sdk.AttributeValue],
  schema_url : String,
  cache : Array[(Map[String, @sdk.AttributeValue], String, String)],
) -> String {
  for entry in cache {
    if entry.1 == schema_url && resources_equal(entry.0, resource) {
      return entry.2
    }
  }
  let key = resource_key_with_schema(resource, schema_url)
  cache.push((resource, schema_url, key))
  key
}

///|
fn group_spans(spans : Array[@sdk.SpanData]) -> Array[ResourceGroup] {
  let groups : Array[ResourceGroup] = []
  let mut resource_index : Map[String, Int32]? = None
  let mut last_resource : Map[String, @sdk.AttributeValue]? = None
  let mut last_schema_url = ""
  // Index of the group for `last_resource`.
  let mut last_index = -1
  // Whether the key of `groups[last_index]` has not been registered in
  // `resource_index` yet.
  let mut unindexed = false
  // Keys of resources already seen, keyed by physical identity. Allocated on
  // the first switch away from a resource.
  let mut known_resource_keys : Array[
    (Map[String, @sdk.AttributeValue], String, String),
  ]? = None
  // Scope group of the last matched span.
  let mut cached_group_index = -1
  let mut cached_scope : ScopeGroup? = None
  for data in spans {
    let data_resource = data.resource.as_map()
    let data_schema_url = data.resource.schema_url()
    let index = match last_resource {
      Some(resource) =>
        if resources_equal(resource, data_resource) &&
          last_schema_url == data_schema_url {
          last_index
        } else {
          let keys = match known_resource_keys {
            Some(keys) => keys
            None => {
              let keys : Array[
                (Map[String, @sdk.AttributeValue], String, String),
              ] = []
              known_resource_keys = Some(keys)
              keys
            }
          }
          if unindexed {
            let index_map : Map[String, Int32] = match resource_index {
              Some(map) => map
              None => {
                let map : Map[String, Int32] = Map([])
                resource_index = Some(map)
                map
              }
            }
            // The key of a newly created group is computed on the first
            // switch away from it.
            let key = cached_resource_key(
              groups[last_index].resource,
              groups[last_index].schema_url,
              keys,
            )
            index_map.set(key, last_index)
            unindexed = false
          }
          let key = cached_resource_key(data_resource, data_schema_url, keys)
          let known : Int32? = match resource_index {
            Some(map) => map.get(key)
            None => None
          }
          match known {
            Some(index) => index
            None => {
              groups.push(ResourceGroup::new(data_resource, data_schema_url))
              unindexed = true
              groups.length() - 1
            }
          }
        }
      None => {
        groups.push(ResourceGroup::new(data_resource, data_schema_url))
        unindexed = true
        groups.length() - 1
      }
    }
    last_resource = Some(data_resource)
    last_schema_url = data_schema_url
    last_index = index
    let target = groups[index]
    let span_hint = estimate_span_size(data)
    let cached_hit = match cached_scope {
      Some(scope) =>
        cached_group_index == index &&
        scope.scope_name == data.scope_name &&
        scope.scope_version == data.scope_version &&
        scope.scope_schema_url == data.scope_schema_url &&
        resources_equal(scope.scope_attributes, data.scope_attributes)
      None => false
    }
    let scope_group : ScopeGroup? = if cached_hit {
      cached_scope
    } else {
      find_scope_group(
        target,
        data.scope_name,
        data.scope_version,
        data.scope_schema_url,
        data.scope_attributes,
      )
    }
    match scope_group {
      Some(scope) => {
        scope.spans.push(data)
        scope.size_hint = scope.size_hint + span_hint
        cached_scope = Some(scope)
        cached_group_index = index
      }
      None => {
        let spans_for_scope : Array[@sdk.SpanData] = [data]
        let created = ScopeGroup::new(
          data.scope_name,
          data.scope_version,
          data.scope_schema_url,
          data.scope_attributes,
          spans_for_scope,
          span_hint,
        )
        target.scopes.push(created)
        match target.scope_index {
          Some(scope_index) =>
            scope_index.set(
              scope_group_key(
                created.scope_name,
                created.scope_version,
                created.scope_schema_url,
                created.scope_attributes,
              ),
              target.scopes.length() - 1,
            )
          None => ()
        }
        cached_scope = Some(created)
        cached_group_index = index
      }
    }
    target.size_hint = target.size_hint + span_hint
  }
  groups
}

// Estimate encoded size of resource attributes and of a scope group's
// name/version plus span payloads.

///|
fn resource_size_hint(resource : Map[String, @sdk.AttributeValue]) -> Int32 {
  16 + resource.length() * 48
}

///|
fn scope_size_hint(scope : ScopeGroup) -> Int32 {
  32 +
  scope.scope_name.length() +
  scope.scope_version.length() +
  scope.scope_schema_url.length() +
  estimate_attributes_size(scope.scope_attributes) +
  scope.size_hint
}

// Encode spans as an `ExportTraceServiceRequest` protobuf message.

///|
pub fn encode_trace_request(spans : Array[@sdk.SpanData]) -> Bytes {
  let spans = filter_encodable_spans(spans)
  if spans.length() == 0 {
    return b""
  }
  // When every span shares the same resource and scope, they form a single
  // resource/scope group.
  let first = spans[0]
  let shared_resource = first.resource.as_map()
  if spans_share_one_group(spans, first) {
    let mut spans_hint = 0
    for data in spans {
      spans_hint = spans_hint + estimate_span_size(data)
    }
    let scopes_hint = 32 +
      first.scope_name.length() +
      first.scope_version.length() +
      first.scope_schema_url.length() +
      estimate_attributes_size(first.scope_attributes) +
      spans_hint
    let total_hint = 64 +
      resource_size_hint(shared_resource) +
      first.resource.schema_url().length() +
      scopes_hint
    let writer = take_root_writer(total_hint)
    let resource_spans_pos = writer.begin_message(1)
    encode_resource(writer, shared_resource)
    let scope_spans_pos = writer.begin_message(2)
    encode_scope(
      writer,
      first.scope_name,
      first.scope_version,
      first.scope_attributes,
    )
    for data in spans {
      encode_span_direct(writer, data)
    }
    if first.scope_schema_url != "" {
      writer.write_string_field(3, first.scope_schema_url)
    }
    writer.end_message(scope_spans_pos)
    if first.resource.schema_url() != "" {
      writer.write_string_field(3, first.resource.schema_url())
    }
    writer.end_message(resource_spans_pos)
    let bytes = writer.to_bytes()
    release_root_writer(writer)
    return bytes
  }
  // Group the spans by resource and scope before encoding.
  let groups = group_spans(spans)
  let mut total_hint = 32
  for group in groups {
    total_hint = total_hint +
      32 +
      resource_size_hint(group.resource) +
      group.schema_url.length()
    for scope in group.scopes {
      total_hint = total_hint + scope_size_hint(scope)
    }
  }
  let writer = take_root_writer(total_hint)
  for group in groups {
    let mut scopes_hint = 0
    for scope in group.scopes {
      scopes_hint = scopes_hint + scope_size_hint(scope)
    }
    let resource_spans = writer.take_scratch_with_capacity(
      32 + resource_size_hint(group.resource) + scopes_hint,
    )
    encode_resource(resource_spans, group.resource)
    for scope in group.scopes {
      let scope_spans = resource_spans.take_scratch_with_capacity(
        32 + scope_size_hint(scope),
      )
      encode_scope(
        scope_spans,
        scope.scope_name,
        scope.scope_version,
        scope.scope_attributes,
      )
      for span in scope.spans {
        encode_span_direct(scope_spans, span)
      }
      if scope.scope_schema_url != "" {
        scope_spans.write_string_field(3, scope.scope_schema_url)
      }
      resource_spans.append_message(2, scope_spans)
    }
    if group.schema_url != "" {
      resource_spans.write_string_field(3, group.schema_url)
    }
    writer.append_message(1, resource_spans)
  }
  let bytes = writer.to_bytes()
  release_root_writer(writer)
  bytes
}
