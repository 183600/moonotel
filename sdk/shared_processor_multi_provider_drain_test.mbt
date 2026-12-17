// When two providers share a processor, shutdown requests deferred by an
// in-flight export must all finish draining their processors before any
// provider closes a shared exporter.

///|
struct SharedProcessorProviderExporter {
  first : Ref[@sdk.TracerProviderSdk?]
  second : Ref[@sdk.TracerProviderSdk?]
  exported : Ref[Array[String]]
  shutdowns : Ref[Int32]
  mut closed : Bool
}

///|
pub impl @sdk.SpanExporter for SharedProcessorProviderExporter with fn export_spans(
  self,
  spans,
) {
  if self.closed {
    return @sdk.ExportFailure("exporter is shut down")
  }
  for data in spans {
    self.exported.val.push(data.name)
  }
  let first = self.first.val
  let second = self.second.val
  self.first.val = None
  self.second.val = None
  match first {
    Some(provider) => provider.shutdown()
    None => ()
  }
  match second {
    Some(provider) => provider.shutdown()
    None => ()
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for SharedProcessorProviderExporter with fn shutdown(
  self,
) {
  self.closed = true
  self.shutdowns.val = self.shutdowns.val + 1
}

///|
test "providers sharing a draining processor drain all their processors before closing the exporter" {
  let exporter : SharedProcessorProviderExporter = {
    first: Ref(None),
    second: Ref(None),
    exported: Ref([]),
    shutdowns: Ref(0),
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
      service_name="shared-processor-drain-first",
    )
    .with_span_processor(shared)
    .with_sampler(@sdk.Sampler::always_on())
  let second = @sdk.TracerProviderSdk::new(
      service_name="shared-processor-drain-second",
    )
    .with_span_processors([shared, later])
    .with_sampler(@sdk.Sampler::always_on())
  exporter.first.val = Some(first)
  exporter.second.val = Some(second)
  shared.on_end(probe_span("shared"))
  later.on_end(probe_span("later"))
  shared.drain_before_shutdown()
  assert_eq(exporter.exported.val, ["shared", "later"])
  assert_true(exporter.closed)
  assert_eq(exporter.shutdowns.val, 2)
  assert_true(first.is_shutdown())
  assert_true(second.is_shutdown())
  assert_true(shared.is_shutdown())
  assert_true(later.is_shutdown())
}

///|
test "providers sharing a simple exporting processor drain all their processors before closing the exporter" {
  let exporter : SharedProcessorProviderExporter = {
    first: Ref(None),
    second: Ref(None),
    exported: Ref([]),
    shutdowns: Ref(0),
    closed: false,
  }
  let shared = @sdk.SimpleSpanProcessor::new(exporter)
  let later = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=8,
    flush_interval_millis=1000000,
  )
  let first = @sdk.TracerProviderSdk::new(
      service_name="shared-simple-drain-first",
    )
    .with_span_processor(shared)
    .with_sampler(@sdk.Sampler::always_on())
  let second = @sdk.TracerProviderSdk::new(
      service_name="shared-simple-drain-second",
    )
    .with_span_processors([shared, later])
    .with_sampler(@sdk.Sampler::always_on())
  exporter.first.val = Some(first)
  exporter.second.val = Some(second)
  later.on_end(probe_span("later"))
  shared.on_end(probe_span("shared"))
  assert_eq(exporter.exported.val, ["shared", "later"])
  assert_true(exporter.closed)
  assert_eq(exporter.shutdowns.val, 2)
  assert_true(first.is_shutdown())
  assert_true(second.is_shutdown())
  assert_true(shared.is_shutdown())
  assert_true(later.is_shutdown())
}

///|
test "providers sharing an exporting multi processor drain all their processors before closing the exporter" {
  let exporter : SharedProcessorProviderExporter = {
    first: Ref(None),
    second: Ref(None),
    exported: Ref([]),
    shutdowns: Ref(0),
    closed: false,
  }
  let child = @sdk.BatchSpanProcessor::new(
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
  let multi = @sdk.MultiSpanProcessor::new(processors=[child])
  let first = @sdk.TracerProviderSdk::new(
      service_name="shared-multi-drain-first",
    )
    .with_span_processor(multi)
    .with_sampler(@sdk.Sampler::always_on())
  let second = @sdk.TracerProviderSdk::new(
      service_name="shared-multi-drain-second",
    )
    .with_span_processors([multi, later])
    .with_sampler(@sdk.Sampler::always_on())
  exporter.first.val = Some(first)
  exporter.second.val = Some(second)
  child.on_end(probe_span("shared"))
  later.on_end(probe_span("later"))
  child.drain_before_shutdown()
  assert_eq(exporter.exported.val, ["shared", "later"])
  assert_true(exporter.closed)
  assert_eq(exporter.shutdowns.val, 2)
  assert_true(first.is_shutdown())
  assert_true(second.is_shutdown())
  assert_true(multi.is_shutdown())
  assert_true(child.is_shutdown())
  assert_true(later.is_shutdown())
}
