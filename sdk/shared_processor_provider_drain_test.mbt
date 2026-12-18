///|
struct SharedProviderDeferredDrainExporter {
  second_provider : Ref[@sdk.TracerProviderSdk?]
  exported : Ref[Array[String]]
  mut reenter : Bool
  mut closed : Bool
}

///|
pub impl @sdk.SpanExporter for SharedProviderDeferredDrainExporter with fn export_spans(
  self,
  spans,
) {
  if self.closed {
    return @sdk.ExportFailure("exporter is shut down")
  }
  for data in spans {
    self.exported.val.push(data.name)
  }
  if self.reenter {
    self.reenter = false
    match self.second_provider.val {
      Some(provider) => provider.shutdown()
      None => ()
    }
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for SharedProviderDeferredDrainExporter with fn shutdown(
  self,
) {
  self.closed = true
}

///|
test "provider-owned drain defers another provider's shutdown until all processors drain" {
  let exporter : SharedProviderDeferredDrainExporter = {
    second_provider: Ref(None),
    exported: Ref([]),
    reenter: true,
    closed: false,
  }
  let shared = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=8,
    flush_interval_millis=1000000,
  )
  let later = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=8,
    flush_interval_millis=1000000,
  )
  let first = @sdk.TracerProviderSdk::new(
      service_name="shared-provider-drain-first",
    )
    .with_span_processors([shared, later])
    .with_sampler(@sdk.Sampler::always_on())
  let second = @sdk.TracerProviderSdk::new(
      service_name="shared-provider-drain-second",
    )
    .with_span_processor(shared)
    .with_sampler(@sdk.Sampler::always_on())
  exporter.second_provider.val = Some(second)
  shared.on_end(probe_span("shared"))
  later.on_end(probe_span("later"))
  first.shutdown()
  assert_eq(exporter.exported.val, ["shared", "later"])
  assert_true(exporter.closed)
  assert_true(first.is_shutdown())
  assert_true(second.is_shutdown())
  assert_true(shared.is_shutdown())
  assert_true(later.is_shutdown())
}

///|
test "provider-owned multi drain defers another provider's shutdown until all processors drain" {
  let exporter : SharedProviderDeferredDrainExporter = {
    second_provider: Ref(None),
    exported: Ref([]),
    reenter: true,
    closed: false,
  }
  let child = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=8,
    flush_interval_millis=1000000,
  )
  let multi = @sdk.MultiSpanProcessor::new(processors=[child])
  let later = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=8,
    flush_interval_millis=1000000,
  )
  let first = @sdk.TracerProviderSdk::new(
      service_name="shared-multi-provider-drain-first",
    )
    .with_span_processors([multi, later])
    .with_sampler(@sdk.Sampler::always_on())
  let second = @sdk.TracerProviderSdk::new(
      service_name="shared-multi-provider-drain-second",
    )
    .with_span_processor(multi)
    .with_sampler(@sdk.Sampler::always_on())
  exporter.second_provider.val = Some(second)
  child.on_end(probe_span("shared"))
  later.on_end(probe_span("later"))
  first.shutdown()
  assert_eq(exporter.exported.val, ["shared", "later"])
  assert_true(exporter.closed)
  assert_true(first.is_shutdown())
  assert_true(second.is_shutdown())
  assert_true(multi.is_shutdown())
  assert_true(child.is_shutdown())
  assert_true(later.is_shutdown())
}
