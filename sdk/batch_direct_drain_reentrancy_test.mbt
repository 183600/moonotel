///|
struct GuardedSharedExporter {
  provider : Ref[@sdk.TracerProviderSdk?]
  mut trigger : Bool
  mut active : Int32
  mut max_active : Int32
  exported : Array[String]
  mut shutdown_called : Bool
}

///|
pub impl @sdk.SpanExporter for GuardedSharedExporter with fn export_spans(
  self,
  spans,
) {
  self.active = self.active + 1
  if self.active > self.max_active {
    self.max_active = self.active
  }
  if self.shutdown_called || self.active > 1 {
    self.active = self.active - 1
    return @sdk.ExportFailure("exporter reentered")
  }
  for data in spans {
    self.exported.push(data.name)
  }
  if self.trigger {
    self.trigger = false
    match self.provider.val {
      Some(provider) => provider.shutdown()
      None => ()
    }
  }
  self.active = self.active - 1
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for GuardedSharedExporter with fn shutdown(self) {
  self.shutdown_called = true
}

///|
pub extend GuardedSharedExporter with @sdk.SpanExporter::{
  export_spans,
  shutdown,
}

///|
test "direct batch shutdown defers sibling drain until exporter returns" {
  let exporter : GuardedSharedExporter = {
    provider: Ref(None),
    trigger: true,
    active: 0,
    max_active: 0,
    exported: [],
    shutdown_called: false,
  }
  let first = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=10,
    max_export_batch_size=10,
    flush_interval_millis=1000000,
  )
  let second = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=10,
    max_export_batch_size=10,
    flush_interval_millis=1000000,
  )
  let provider = @sdk.TracerProviderSdk::new(
      service_name="direct-drain-guarded-exporter",
    )
    .with_span_processors([first, second])
    .with_sampler(@sdk.Sampler::always_on())
  exporter.provider.val = Some(provider)
  first.on_end(probe_span("first"))
  second.on_end(probe_span("second"))
  first.shutdown()
  assert_eq(exporter.max_active, 1)
  assert_eq(exporter.exported, ["first", "second"])
  assert_true(provider.is_shutdown())
  assert_true(first.is_shutdown())
  assert_true(second.is_shutdown())
}

///|
test "direct batch drain defers sibling drain until exporter returns" {
  let exporter : GuardedSharedExporter = {
    provider: Ref(None),
    trigger: true,
    active: 0,
    max_active: 0,
    exported: [],
    shutdown_called: false,
  }
  let first = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=10,
    max_export_batch_size=10,
    flush_interval_millis=1000000,
  )
  let second = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=10,
    max_export_batch_size=10,
    flush_interval_millis=1000000,
  )
  let provider = @sdk.TracerProviderSdk::new(
      service_name="direct-drain-before-shutdown-guarded",
    )
    .with_span_processors([first, second])
    .with_sampler(@sdk.Sampler::always_on())
  exporter.provider.val = Some(provider)
  first.on_end(probe_span("first"))
  second.on_end(probe_span("second"))
  first.drain_before_shutdown()
  assert_eq(exporter.max_active, 1)
  assert_eq(exporter.exported, ["first", "second"])
  assert_true(provider.is_shutdown())
  assert_true(first.is_shutdown())
  assert_true(second.is_shutdown())
}

///|
test "nested direct batch drain defers sibling drain until exporter returns" {
  let exporter : GuardedSharedExporter = {
    provider: Ref(None),
    trigger: true,
    active: 0,
    max_active: 0,
    exported: [],
    shutdown_called: false,
  }
  let child = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=10,
    max_export_batch_size=10,
    flush_interval_millis=1000000,
  )
  let multi = @sdk.MultiSpanProcessor::new(processors=[child])
  let sibling = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=10,
    max_export_batch_size=10,
    flush_interval_millis=1000000,
  )
  let provider = @sdk.TracerProviderSdk::new(
      service_name="nested-direct-drain-guarded",
    )
    .with_span_processors([multi, sibling])
    .with_sampler(@sdk.Sampler::always_on())
  exporter.provider.val = Some(provider)
  child.on_end(probe_span("first"))
  sibling.on_end(probe_span("second"))
  child.drain_before_shutdown()
  assert_eq(exporter.max_active, 1)
  assert_eq(exporter.exported, ["first", "second"])
  assert_true(provider.is_shutdown())
  assert_true(multi.is_shutdown())
  assert_true(child.is_shutdown())
  assert_true(sibling.is_shutdown())
}
