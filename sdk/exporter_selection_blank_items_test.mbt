///|
test "explicit_exporter_lists_ignore_blank_entries" {
  assert_true(@sdk.exporter_selected(Some(["", "otlp"]), "otlp"))
  assert_true(@sdk.exporter_selected(Some([" ", "\tconsole", ""]), "console"))
  assert_false(@sdk.exporter_selected(Some(["", " "]), "otlp"))
  assert_false(@sdk.exporter_selected(Some(["", "none", "otlp"]), "otlp"))
  assert_false(@sdk.exporter_selected(Some(["otlp", ""]), ""))
}

///|
test "environment_exporter_lists_ignore_blank_entries" {
  @env.set_env_var("OTEL_TRACES_EXPORTER", ",otlp,,console,")
  assert_true(@sdk.traces_exporter_enabled("otlp"))
  assert_true(@sdk.traces_exporter_enabled("console"))
  assert_false(@sdk.traces_exporter_enabled("zipkin"))
  assert_false(@sdk.traces_exporter_disabled())
  @env.set_env_var("OTEL_TRACES_EXPORTER", " , none , ")
  assert_true(@sdk.traces_exporter_disabled())
  assert_false(@sdk.traces_exporter_enabled("otlp"))
  @env.unset_env_var("OTEL_TRACES_EXPORTER")
}
