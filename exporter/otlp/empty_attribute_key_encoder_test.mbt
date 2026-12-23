// OTLP encoders must not emit attributes whose key is empty, even when a
// caller constructs `SpanData` manually. Resource and SDK-created attributes
// already filter these keys; these tests cover the remaining manual fields.

///|
fn empty_key_protobuf_attributes(
  fields : Array[Field],
  number : Int32,
) -> Array[String] {
  let keys : Array[String] = []
  for attribute in fields_of(fields, number) {
    let kv = parse_fields(attribute.payload)
    keys.push(first_of(kv, 1).unwrap().payload |> @utf8.decode_lossy)
  }
  keys
}

///|
fn empty_key_link_template() -> @sdk.SpanLink {
  let link = json_test_span().links[0]
  @sdk.SpanLink::new(link.span_context)
}

///|
fn empty_key_span_with_all_attribute_kinds(only_empty : Bool) -> @sdk.SpanData {
  let span_attributes : Map[String, @sdk.AttributeValue] = Map([])
  span_attributes.set("", @sdk.StringValue("invalid"))
  let event_attributes : Map[String, @sdk.AttributeValue] = Map([])
  event_attributes.set("", @sdk.StringValue("invalid"))
  let link_attributes : Map[String, @sdk.AttributeValue] = Map([])
  link_attributes.set("", @sdk.StringValue("invalid"))
  let scope_attributes : Map[String, @sdk.AttributeValue] = Map([])
  scope_attributes.set("", @sdk.StringValue("invalid"))
  if !only_empty {
    span_attributes.set("kept.span", @sdk.StringValue("span"))
    event_attributes.set("kept.event", @sdk.StringValue("event"))
    link_attributes.set("kept.link", @sdk.StringValue("link"))
    scope_attributes.set("kept.scope", @sdk.StringValue("scope"))
  }
  let base = sample_span()
  {
    ..base,
    attributes: span_attributes,
    events: [
      {
        name: "event",
        time_unix_nano: base.start_time_unix_nano,
        attributes: event_attributes,
        dropped_attributes_count: 0,
      },
    ],
    links: [
      @sdk.SpanLink::new(
        empty_key_link_template().span_context,
        attributes=link_attributes,
      ),
    ],
    scope_attributes,
  }
}

///|
test "otlp_protobuf_encoder_omits_empty_attribute_keys" {
  let span_fields = link_test_span_fields(
    empty_key_span_with_all_attribute_kinds(false),
  )
  assert_eq(empty_key_protobuf_attributes(span_fields, 9), ["kept.span"])
  let events = fields_of(span_fields, 11)
  assert_eq(events.length(), 1)
  let event_fields = parse_fields(events[0].payload)
  assert_eq(empty_key_protobuf_attributes(event_fields, 3), ["kept.event"])
  let links = fields_of(span_fields, 13)
  assert_eq(links.length(), 1)
  let link_fields = parse_fields(links[0].payload)
  assert_eq(empty_key_protobuf_attributes(link_fields, 4), ["kept.link"])
  // The scope lives outside the span message: resourceSpans.scopeSpans[0].
  let encoded = @otlp.encode_trace_request([
    empty_key_span_with_all_attribute_kinds(false),
  ])
  let request = parse_fields(encoded.exact_view())
  let resource_spans = parse_fields(fields_of(request, 1)[0].payload)
  let scope_spans = parse_fields(first_of(resource_spans, 2).unwrap().payload)
  let scope = parse_fields(first_of(scope_spans, 1).unwrap().payload)
  assert_eq(empty_key_protobuf_attributes(scope, 3), ["kept.scope"])
}

///|
test "otlp_protobuf_grouping_ignores_empty_attribute_keys" {
  let valid = empty_key_span_with_all_attribute_kinds(false)
  let second_scope_attributes : Map[String, @sdk.AttributeValue] = Map([])
  second_scope_attributes.set("kept.scope", @sdk.StringValue("scope"))
  second_scope_attributes.set("", @sdk.StringValue("invalid"))
  let with_empty_key = { ..valid, scope_attributes: second_scope_attributes, }
  let encoded = @otlp.encode_trace_request([valid, with_empty_key])
  let request = parse_fields(encoded.exact_view())
  let resource_spans = fields_of(request, 1)
  assert_eq(resource_spans.length(), 1)
  let resource_fields = parse_fields(resource_spans[0].payload)
  let scope_spans = fields_of(resource_fields, 2)
  assert_eq(scope_spans.length(), 1)
  let scope_fields = parse_fields(scope_spans[0].payload)
  assert_eq(fields_of(scope_fields, 2).length(), 2)
}

///|
fn empty_key_json_attr_keys(attributes : Json) -> Array[String] {
  let keys : Array[String] = []
  for attribute in json_array_value(attributes) {
    keys.push(json_string_value(json_member(attribute, "key")))
  }
  keys
}

///|
test "otlp_json_encoder_omits_empty_attribute_keys" {
  let encoded = @otlp.encode_trace_request_json([
    empty_key_span_with_all_attribute_kinds(false),
  ])
  let root = parse_json_text(@utf8.decode_lossy(encoded))
  let resource_spans = json_array_value(json_member(root, "resourceSpans"))[0]
  let scope_spans = json_array_value(json_member(resource_spans, "scopeSpans"))[0]
  let scope = json_member(scope_spans, "scope")
  assert_eq(empty_key_json_attr_keys(json_member(scope, "attributes")), [
    "kept.scope",
  ])
  let span = json_array_value(json_member(scope_spans, "spans"))[0]
  assert_eq(empty_key_json_attr_keys(json_member(span, "attributes")), [
    "kept.span",
  ])
  let event = json_array_value(json_member(span, "events"))[0]
  assert_eq(empty_key_json_attr_keys(json_member(event, "attributes")), [
    "kept.event",
  ])
  let link = json_array_value(json_member(span, "links"))[0]
  assert_eq(empty_key_json_attr_keys(json_member(link, "attributes")), [
    "kept.link",
  ])
}

///|
test "otlp_json_encoder_omits_attribute_lists_with_only_empty_keys" {
  let encoded = @otlp.encode_trace_request_json([
    empty_key_span_with_all_attribute_kinds(true),
  ])
  let root = parse_json_text(@utf8.decode_lossy(encoded))
  let resource_spans = json_array_value(json_member(root, "resourceSpans"))[0]
  let scope_spans = json_array_value(json_member(resource_spans, "scopeSpans"))[0]
  let scope = json_member(scope_spans, "scope")
  assert_false(json_has_member(scope, "attributes"))
  let span = json_array_value(json_member(scope_spans, "spans"))[0]
  assert_false(json_has_member(span, "attributes"))
  let event = json_array_value(json_member(span, "events"))[0]
  assert_false(json_has_member(event, "attributes"))
  let link = json_array_value(json_member(span, "links"))[0]
  assert_false(json_has_member(link, "attributes"))
}
