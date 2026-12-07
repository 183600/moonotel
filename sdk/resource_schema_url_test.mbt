// Tests for resource schema URL accessors and merge semantics.

///|
test "resource_schema_url_defaults_to_empty" {
  assert_eq(@sdk.Resource::empty().schema_url(), "")
  assert_eq(@sdk.Resource::new().schema_url(), "")
  assert_eq(
    @sdk.Resource::new(attributes=Map([("k", @sdk.StringValue("v"))])).schema_url(),
    "",
  )
}

///|
test "resource_new_preserves_schema_url" {
  let resource = @sdk.Resource::new(
    attributes=Map([("k", @sdk.StringValue("v"))]),
    schema_url="https://opentelemetry.io/schemas/1.27.0",
  )
  assert_eq(resource.schema_url(), "https://opentelemetry.io/schemas/1.27.0")
  assert_eq(resource.get("k"), Some(@sdk.StringValue("v")))
}

///|
test "resource_with_schema_url_returns_a_copy" {
  let base = @sdk.Resource::new(
    attributes=Map([("k", @sdk.StringValue("v"))]),
    schema_url="https://old.example/schema",
  )
  let derived = base.with_schema_url("https://new.example/schema")
  assert_eq(derived.schema_url(), "https://new.example/schema")
  assert_eq(base.schema_url(), "https://old.example/schema")
  assert_eq(derived.get("k"), Some(@sdk.StringValue("v")))
}

///|
test "resource_merge_keeps_schema_url_when_one_side_is_empty" {
  let schema = @sdk.Resource::new(schema_url="https://example.com/schema")
  assert_eq(
    @sdk.Resource::empty().merge(schema).schema_url(),
    "https://example.com/schema",
  )
  assert_eq(
    schema.merge(@sdk.Resource::empty()).schema_url(),
    "https://example.com/schema",
  )
  assert_eq(
    @sdk.Resource::empty().merge(@sdk.Resource::empty()).schema_url(),
    "",
  )
}

///|
test "resource_merge_keeps_matching_schema_url" {
  let base = @sdk.Resource::new(
    attributes=Map([("a", @sdk.StringValue("1"))]),
    schema_url="https://example.com/schema",
  )
  let other = @sdk.Resource::new(
    attributes=Map([("b", @sdk.StringValue("2"))]),
    schema_url="https://example.com/schema",
  )
  let merged = base.merge(other)
  assert_eq(merged.schema_url(), "https://example.com/schema")
  assert_eq(merged.get("a"), Some(@sdk.StringValue("1")))
  assert_eq(merged.get("b"), Some(@sdk.StringValue("2")))
}

///|
test "resource_merge_clears_conflicting_schema_url" {
  let base = @sdk.Resource::new(
    attributes=Map([("a", @sdk.StringValue("1"))]),
    schema_url="https://one.example/schema",
  )
  let other = @sdk.Resource::new(
    attributes=Map([("b", @sdk.StringValue("2"))]),
    schema_url="https://two.example/schema",
  )
  let merged = base.merge(other)
  assert_eq(merged.schema_url(), "")
  assert_eq(merged.get("a"), Some(@sdk.StringValue("1")))
  assert_eq(merged.get("b"), Some(@sdk.StringValue("2")))
  assert_eq(base.schema_url(), "https://one.example/schema")
  assert_eq(other.schema_url(), "https://two.example/schema")
}
