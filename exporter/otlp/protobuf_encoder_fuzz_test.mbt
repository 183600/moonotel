// Randomized tests for the OTLP protobuf encoder.
//
// The encoder groups spans by resource and scope, estimates buffer sizes and
// writes a deeply nested protobuf message. Every random batch must decode back
// to the same span model: identical identifiers, names, kinds, times, flags,
// attributes, events, links and status, and every span must live under the
// resource and scope it was encoded with.

///|
fn pb_optional_text(fields : Array[Field], number : Int32) -> String {
  match first_of(fields, number) {
    Some(field) => field.payload |> @utf8.decode_lossy
    None => ""
  }
}

///|
fn pb_span_key(data : @sdk.SpanData) -> String {
  data.span_context.trace_id_hex() + ":" + data.span_context.span_id_hex()
}

///|
fn pb_span_key_from_fields(fields : Array[Field]) -> String {
  let trace_id = @api.bytes_to_hex(
    first_of(fields, 1).unwrap().payload.to_array().map(byte_to_int),
  )
  let span_id = @api.bytes_to_hex(
    first_of(fields, 2).unwrap().payload.to_array().map(byte_to_int),
  )
  trace_id + ":" + span_id
}

///|
fn pb_array_elements(any_fields : Array[Field]) -> Array[Field] raise {
  assert_eq(any_fields.length(), 1)
  let array = first_of(any_fields, 5).unwrap()
  assert_eq(array.wire, 2)
  fields_of(parse_fields(array.payload), 1)
}

///|
fn pb_check_string_array(
  any_fields : Array[Field],
  items : Array[String],
) -> Unit raise {
  let elements = pb_array_elements(any_fields)
  assert_eq(elements.length(), items.length())
  let mut i = 0
  while i < items.length() {
    let element = parse_fields(elements[i].payload)
    assert_eq(element.length(), 1)
    let value = first_of(element, 1).unwrap()
    assert_eq(value.wire, 2)
    assert_eq(value.payload |> @utf8.decode_lossy, items[i])
    i = i + 1
  }
}

///|
fn pb_check_bool_array(
  any_fields : Array[Field],
  items : Array[Bool],
) -> Unit raise {
  let elements = pb_array_elements(any_fields)
  assert_eq(elements.length(), items.length())
  let mut i = 0
  while i < items.length() {
    let element = parse_fields(elements[i].payload)
    assert_eq(element.length(), 1)
    let value = first_of(element, 2).unwrap()
    assert_eq(value.wire, 0)
    assert_eq(value.varint, if items[i] { 1UL } else { 0UL })
    i = i + 1
  }
}

///|
fn pb_check_int_array(
  any_fields : Array[Field],
  items : Array[Int64],
) -> Unit raise {
  let elements = pb_array_elements(any_fields)
  assert_eq(elements.length(), items.length())
  let mut i = 0
  while i < items.length() {
    let element = parse_fields(elements[i].payload)
    assert_eq(element.length(), 1)
    let value = first_of(element, 3).unwrap()
    assert_eq(value.wire, 0)
    assert_eq(value.varint, items[i].reinterpret_as_uint64())
    i = i + 1
  }
}

///|
fn pb_check_double_array(
  any_fields : Array[Field],
  items : Array[Double],
) -> Unit raise {
  let elements = pb_array_elements(any_fields)
  assert_eq(elements.length(), items.length())
  let mut i = 0
  while i < items.length() {
    let element = parse_fields(elements[i].payload)
    assert_eq(element.length(), 1)
    let value = first_of(element, 4).unwrap()
    assert_eq(value.wire, 1)
    assert_eq(fixed64_value(value.payload), items[i].reinterpret_as_uint64())
    i = i + 1
  }
}

///|
fn pb_check_any_value(
  any_fields : Array[Field],
  expected : @sdk.AttributeValue,
) -> Unit raise {
  // Exactly one value variant is written.
  assert_eq(any_fields.length(), 1)
  match expected {
    @sdk.StringValue(text) => {
      assert_eq(any_fields[0].number, 1)
      assert_eq(any_fields[0].wire, 2)
      assert_eq(any_fields[0].payload |> @utf8.decode_lossy, text)
    }
    @sdk.BoolValue(flag) => {
      assert_eq(any_fields[0].number, 2)
      assert_eq(any_fields[0].wire, 0)
      assert_eq(any_fields[0].varint, if flag { 1UL } else { 0UL })
    }
    @sdk.IntValue(number) => {
      assert_eq(any_fields[0].number, 3)
      assert_eq(any_fields[0].wire, 0)
      assert_eq(any_fields[0].varint, number.reinterpret_as_uint64())
    }
    @sdk.DoubleValue(number) => {
      assert_eq(any_fields[0].number, 4)
      assert_eq(any_fields[0].wire, 1)
      assert_eq(
        fixed64_value(any_fields[0].payload),
        number.reinterpret_as_uint64(),
      )
    }
    @sdk.StringArrayValue(items) => {
      assert_eq(any_fields[0].number, 5)
      pb_check_string_array(any_fields, items)
    }
    @sdk.BoolArrayValue(items) => {
      assert_eq(any_fields[0].number, 5)
      pb_check_bool_array(any_fields, items)
    }
    @sdk.IntArrayValue(items) => {
      assert_eq(any_fields[0].number, 5)
      pb_check_int_array(any_fields, items)
    }
    @sdk.DoubleArrayValue(items) => {
      assert_eq(any_fields[0].number, 5)
      pb_check_double_array(any_fields, items)
    }
  }
}

///|
fn pb_check_attributes(
  fields : Array[Field],
  number : Int32,
  expected : Map[String, @sdk.AttributeValue],
) -> Unit raise {
  let entries = fields_of(fields, number)
  let mut expected_count = 0
  for key, _ in expected {
    if key != "" {
      expected_count = expected_count + 1
    }
  }
  assert_eq(entries.length(), expected_count)
  let seen : Map[String, Bool] = Map([])
  for entry in entries {
    let kv = parse_fields(entry.payload)
    assert_eq(kv.length(), 2)
    let key = first_of(kv, 1).unwrap()
    assert_eq(key.wire, 2)
    let key_text = key.payload |> @utf8.decode_lossy
    if key_text == "" {
      abort("unexpected empty attribute key")
    }
    match expected.get(key_text) {
      Some(value) => {
        assert_false(seen.contains(key_text))
        seen.set(key_text, true)
        pb_check_any_value(
          parse_fields(first_of(kv, 2).unwrap().payload),
          value,
        )
      }
      None => abort("unexpected attribute: " + key_text)
    }
  }
  assert_eq(seen.length(), expected_count)
}

///|
fn pb_check_event(fields : Array[Field], event : @sdk.SpanEvent) -> Unit raise {
  assert_eq(
    fixed64_value(first_of(fields, 1).unwrap().payload),
    event.time_unix_nano.reinterpret_as_uint64(),
  )
  assert_eq(pb_optional_text(fields, 2), event.name)
  pb_check_attributes(fields, 3, event.attributes)
  match first_of(fields, 4) {
    Some(dropped) =>
      assert_eq(dropped.varint, event.dropped_attributes_count.to_uint64())
    None => assert_eq(event.dropped_attributes_count, 0)
  }
}

///|
fn pb_check_link(fields : Array[Field], link : @sdk.SpanLink) -> Unit raise {
  assert_eq(
    @api.bytes_to_hex(
      first_of(fields, 1).unwrap().payload.to_array().map(byte_to_int),
    ),
    link.span_context.trace_id_hex(),
  )
  assert_eq(
    @api.bytes_to_hex(
      first_of(fields, 2).unwrap().payload.to_array().map(byte_to_int),
    ),
    link.span_context.span_id_hex(),
  )
  assert_eq(pb_optional_text(fields, 3), link.span_context.tracestate())
  pb_check_attributes(fields, 4, link.attributes)
  match first_of(fields, 5) {
    Some(dropped) =>
      assert_eq(dropped.varint, link.dropped_attributes_count.to_uint64())
    None => assert_eq(link.dropped_attributes_count, 0)
  }
  let flags = first_of(fields, 6).unwrap()
  assert_eq(flags.wire, 5)
  assert_eq(fixed32_value(flags), jf_expected_link_flags(link))
}

///|
fn pb_check_span(fields : Array[Field], data : @sdk.SpanData) -> Unit raise {
  assert_eq(
    @api.bytes_to_hex(
      first_of(fields, 1).unwrap().payload.to_array().map(byte_to_int),
    ),
    data.span_context.trace_id_hex(),
  )
  assert_eq(
    @api.bytes_to_hex(
      first_of(fields, 2).unwrap().payload.to_array().map(byte_to_int),
    ),
    data.span_context.span_id_hex(),
  )
  assert_eq(pb_optional_text(fields, 3), data.span_context.tracestate())
  let parent = first_of(fields, 4)
  if data.parent_span_id.length() == 8 && !@api.is_zero(data.parent_span_id) {
    assert_eq(
      @api.bytes_to_hex(parent.unwrap().payload.to_array().map(byte_to_int)),
      @api.bytes_to_hex(data.parent_span_id),
    )
  } else {
    assert_true(parent is None)
  }
  assert_eq(pb_optional_text(fields, 5), data.name)
  assert_eq(
    first_of(fields, 6).unwrap().varint,
    data.kind.otlp_value().to_uint64(),
  )
  assert_eq(
    fixed64_value(first_of(fields, 7).unwrap().payload),
    data.start_time_unix_nano.reinterpret_as_uint64(),
  )
  assert_eq(
    fixed64_value(first_of(fields, 8).unwrap().payload),
    data.end_time_unix_nano.reinterpret_as_uint64(),
  )
  pb_check_attributes(fields, 9, data.attributes)
  match first_of(fields, 10) {
    Some(dropped) =>
      assert_eq(dropped.varint, data.dropped_attributes_count.to_uint64())
    None => assert_eq(data.dropped_attributes_count, 0)
  }
  let events = fields_of(fields, 11)
  assert_eq(events.length(), data.events.length())
  let mut i = 0
  while i < data.events.length() {
    pb_check_event(parse_fields(events[i].payload), data.events[i])
    i = i + 1
  }
  match first_of(fields, 12) {
    Some(dropped) =>
      assert_eq(dropped.varint, data.dropped_events_count.to_uint64())
    None => assert_eq(data.dropped_events_count, 0)
  }
  let links = fields_of(fields, 13)
  assert_eq(links.length(), data.links.length())
  let mut j = 0
  while j < data.links.length() {
    pb_check_link(parse_fields(links[j].payload), data.links[j])
    j = j + 1
  }
  match first_of(fields, 14) {
    Some(dropped) =>
      assert_eq(dropped.varint, data.dropped_links_count.to_uint64())
    None => assert_eq(data.dropped_links_count, 0)
  }
  match data.status {
    @api.StatusCode::Unset => assert_true(first_of(fields, 15) is None)
    @api.StatusCode::Ok => {
      let status = parse_fields(first_of(fields, 15).unwrap().payload)
      assert_true(first_of(status, 2) is None)
      assert_eq(first_of(status, 3).unwrap().varint, 1)
    }
    @api.StatusCode::Error => {
      let status = parse_fields(first_of(fields, 15).unwrap().payload)
      if data.status_description == "" {
        assert_true(first_of(status, 2) is None)
      } else {
        assert_eq(pb_optional_text(status, 2), data.status_description)
      }
      assert_eq(first_of(status, 3).unwrap().varint, 2)
    }
  }
  let flags = first_of(fields, 16).unwrap()
  assert_eq(flags.wire, 5)
  assert_eq(fixed32_value(flags), jf_expected_span_flags(data))
}

///|
fn pb_check_trace_request(spans : Array[@sdk.SpanData]) -> Unit raise {
  let encoded = @otlp.encode_trace_request(spans)
  assert_true(encoded.length() > 0)
  let request = parse_fields(encoded.exact_view())
  let resource_spans = fields_of(request, 1)
  // The encoder writes only repeated `resource_spans` fields.
  assert_eq(request.length(), resource_spans.length())
  let expected : Map[String, @sdk.SpanData] = Map([])
  for data in spans {
    expected.set(pb_span_key(data), data)
  }
  assert_eq(expected.length(), spans.length())
  let seen : Map[String, Bool] = Map([])
  for resource_group in resource_spans {
    let group_fields = parse_fields(resource_group.payload)
    let resource_fields = parse_fields(
      first_of(group_fields, 1).unwrap().payload,
    )
    let resource_schema_url = pb_optional_text(group_fields, 3)
    let scopes = fields_of(group_fields, 2)
    assert_true(scopes.length() > 0)
    for scope_group in scopes {
      let scope_fields = parse_fields(scope_group.payload)
      let scope = parse_fields(first_of(scope_fields, 1).unwrap().payload)
      let scope_schema_url = pb_optional_text(scope_fields, 3)
      let span_messages = fields_of(scope_fields, 2)
      assert_true(span_messages.length() > 0)
      for span_message in span_messages {
        let span_fields = parse_fields(span_message.payload)
        let key = pb_span_key_from_fields(span_fields)
        let data = match expected.get(key) {
          Some(data) => data
          None => abort("unexpected span in encoded request: " + key)
        }
        assert_false(seen.contains(key))
        seen.set(key, true)
        // The span must live under its own resource and scope.
        pb_check_attributes(resource_fields, 1, data.resource.as_map())
        assert_eq(resource_schema_url, data.resource.schema_url())
        assert_eq(pb_optional_text(scope, 1), data.scope_name)
        assert_eq(pb_optional_text(scope, 2), data.scope_version)
        pb_check_attributes(scope, 3, data.scope_attributes)
        assert_eq(scope_schema_url, data.scope_schema_url)
        pb_check_span(span_fields, data)
      }
    }
  }
  assert_eq(seen.length(), spans.length())
}

///|
test "fuzz_protobuf_encoder_preserves_random_batches" {
  let rng = JfRng::new(0x0B10_7EC7_5EED_0001L)
  let mut round = 0
  while round < 150 {
    let count = 1 + rng.below(6)
    // Some spans share a resource and scope with the first one so that both
    // the grouping and the interpolation of equal neighbors are exercised.
    let shared = jf_random_span(rng)
    let spans : Array[@sdk.SpanData] = []
    let mut i = 0
    while i < count {
      let base = jf_random_span(rng)
      let data : @sdk.SpanData = if i % 2 == 0 {
        {
          ..base,
          name: "shared-" + i.to_string(),
          resource: shared.resource,
          scope_name: shared.scope_name,
          scope_version: shared.scope_version,
          scope_schema_url: shared.scope_schema_url,
          scope_attributes: shared.scope_attributes,
        }
      } else {
        { ..base, name: "span-" + i.to_string(), }
      }
      spans.push(data)
      i = i + 1
    }
    pb_check_trace_request(spans)
    round = round + 1
  }
}
