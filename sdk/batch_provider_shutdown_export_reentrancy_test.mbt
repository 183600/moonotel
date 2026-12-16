// A provider shutdown requested from `export_spans` must let the in-flight
// export return before draining more spans or closing an exporter that other
// processors still need.

///|
struct ProviderShutdownDuringExportExporter {
  provider : Ref[@sdk.TracerProviderSdk?]
  processor : Ref[&@sdk.SpanProcessor?]
  events : Ref[Array[String]]
  mut armed : Bool
  mut active_exports : Int32
  mut max_active_exports : Int32
  mut shutdown_during_export : Bool
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanExporter for ProviderShutdownDuringExportExporter with fn export_spans(
  self,
  spans,
) {
  self.active_exports = self.active_exports + 1
  if self.active_exports > self.max_active_exports {
    self.max_active_exports = self.active_exports
  }
  for data in spans {
    self.events.val.push("export:" + data.name)
  }
  if self.armed {
    self.armed = false
    match self.processor.val {
      Some(processor) => processor.on_end(probe_span("nested"))
      None => ()
    }
    match self.provider.val {
      Some(provider) => provider.shutdown()
      None => ()
    }
  }
  self.active_exports = self.active_exports - 1
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for ProviderShutdownDuringExportExporter with fn shutdown(
  self,
) {
  if self.active_exports > 0 {
    self.shutdown_during_export = true
  }
  self.shutdowns = self.shutdowns + 1
}

///|
test "provider_shutdown_from_batch_export_does_not_reenter_the_exporter" {
  let exporter : ProviderShutdownDuringExportExporter = {
    provider: Ref(None),
    processor: Ref(None),
    events: Ref([]),
    armed: true,
    active_exports: 0,
    max_active_exports: 0,
    shutdown_during_export: false,
    shutdowns: 0,
  }
  let batch = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=2,
    flush_interval_millis=0,
  )
  let provider = @sdk.TracerProviderSdk::new(
      service_name="provider-shutdown-batch-export",
    )
    .with_span_processor(batch)
    .with_sampler(@sdk.Sampler::always_on())
  exporter.provider.val = Some(provider)
  exporter.processor.val = Some(batch)
  batch.on_end(probe_span("outer-0"))
  batch.on_end(probe_span("outer-1"))
  assert_eq(exporter.max_active_exports, 1)
  assert_eq(exporter.events.val, [
    "export:outer-0", "export:outer-1", "export:nested",
  ])
  assert_false(exporter.shutdown_during_export)
  assert_eq(exporter.shutdowns, 1)
  assert_true(provider.is_shutdown())
  assert_true(batch.is_shutdown())
}

///|
test "provider_shutdown_from_batch_export_keeps_a_shared_exporter_open" {
  let exporter : ProviderShutdownDuringExportExporter = {
    provider: Ref(None),
    processor: Ref(None),
    events: Ref([]),
    armed: true,
    active_exports: 0,
    max_active_exports: 0,
    shutdown_during_export: false,
    shutdowns: 0,
  }
  let batch = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=2,
    flush_interval_millis=0,
  )
  let simple = @sdk.SimpleSpanProcessor::new(exporter)
  let provider = @sdk.TracerProviderSdk::new(
      service_name="provider-shutdown-shared-batch-export",
    )
    .with_span_processors([batch, simple])
    .with_sampler(@sdk.Sampler::always_on())
  exporter.provider.val = Some(provider)
  exporter.processor.val = Some(batch)
  batch.on_end(probe_span("outer-0"))
  batch.on_end(probe_span("outer-1"))
  assert_eq(exporter.max_active_exports, 1)
  assert_eq(exporter.events.val, [
    "export:outer-0", "export:outer-1", "export:nested",
  ])
  assert_false(exporter.shutdown_during_export)
  assert_true(exporter.shutdowns >= 1)
  assert_true(provider.is_shutdown())
  assert_true(batch.is_shutdown())
}

///|
test "provider_shutdown_from_simple_export_keeps_a_shared_exporter_open" {
  let exporter : ProviderShutdownDuringExportExporter = {
    provider: Ref(None),
    processor: Ref(None),
    events: Ref([]),
    armed: true,
    active_exports: 0,
    max_active_exports: 0,
    shutdown_during_export: false,
    shutdowns: 0,
  }
  let batch = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=2,
    flush_interval_millis=0,
  )
  let simple = @sdk.SimpleSpanProcessor::new(exporter)
  let provider = @sdk.TracerProviderSdk::new(
      service_name="provider-shutdown-simple-export",
    )
    .with_span_processors([simple, batch])
    .with_sampler(@sdk.Sampler::always_on())
  exporter.provider.val = Some(provider)
  batch.on_end(probe_span("queued"))
  simple.on_end(probe_span("immediate"))
  assert_eq(exporter.max_active_exports, 1)
  assert_eq(exporter.events.val, ["export:immediate", "export:queued"])
  assert_false(exporter.shutdown_during_export)
  assert_true(exporter.shutdowns >= 1)
  assert_true(provider.is_shutdown())
  assert_true(simple.is_shutdown())
  assert_true(batch.is_shutdown())
}

///|
test "provider_shutdown_from_batch_inside_multi_export_does_not_reenter" {
  let exporter : ProviderShutdownDuringExportExporter = {
    provider: Ref(None),
    processor: Ref(None),
    events: Ref([]),
    armed: true,
    active_exports: 0,
    max_active_exports: 0,
    shutdown_during_export: false,
    shutdowns: 0,
  }
  let batch = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=2,
    flush_interval_millis=0,
  )
  let multi = @sdk.MultiSpanProcessor::new(processors=[batch])
  let provider = @sdk.TracerProviderSdk::new(
      service_name="provider-shutdown-multi-batch-export",
    )
    .with_span_processor(multi)
    .with_sampler(@sdk.Sampler::always_on())
  exporter.provider.val = Some(provider)
  exporter.processor.val = Some(batch)
  batch.on_end(probe_span("outer-0"))
  batch.on_end(probe_span("outer-1"))
  assert_eq(exporter.max_active_exports, 1)
  assert_eq(exporter.events.val, [
    "export:outer-0", "export:outer-1", "export:nested",
  ])
  assert_false(exporter.shutdown_during_export)
  assert_eq(exporter.shutdowns, 1)
  assert_true(provider.is_shutdown())
  assert_true(multi.is_shutdown())
  assert_true(batch.is_shutdown())
}

///|
struct MultiShutdownDuringExport {
  multi : Ref[@sdk.MultiSpanProcessor?]
  processor : Ref[&@sdk.SpanProcessor?]
  events : Ref[Array[String]]
  mut armed : Bool
  mut active_exports : Int32
  mut max_active_exports : Int32
  mut shutdown_during_export : Bool
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanExporter for MultiShutdownDuringExport with fn export_spans(
  self,
  spans,
) {
  self.active_exports = self.active_exports + 1
  if self.active_exports > self.max_active_exports {
    self.max_active_exports = self.active_exports
  }
  for data in spans {
    self.events.val.push("export:" + data.name)
  }
  if self.armed {
    self.armed = false
    match self.processor.val {
      Some(processor) => processor.on_end(probe_span("nested"))
      None => ()
    }
    match self.multi.val {
      Some(multi) => multi.shutdown()
      None => ()
    }
  }
  self.active_exports = self.active_exports - 1
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for MultiShutdownDuringExport with fn shutdown(self) {
  if self.active_exports > 0 {
    self.shutdown_during_export = true
  }
  self.shutdowns = self.shutdowns + 1
}

///|
test "multi_shutdown_from_batch_export_defers_until_the_export_returns" {
  let exporter : MultiShutdownDuringExport = {
    multi: Ref(None),
    processor: Ref(None),
    events: Ref([]),
    armed: true,
    active_exports: 0,
    max_active_exports: 0,
    shutdown_during_export: false,
    shutdowns: 0,
  }
  let batch = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=2,
    flush_interval_millis=0,
  )
  let multi = @sdk.MultiSpanProcessor::new(processors=[batch])
  exporter.multi.val = Some(multi)
  exporter.processor.val = Some(batch)
  batch.on_end(probe_span("outer-0"))
  batch.on_end(probe_span("outer-1"))
  assert_eq(exporter.max_active_exports, 1)
  assert_eq(exporter.events.val, [
    "export:outer-0", "export:outer-1", "export:nested",
  ])
  assert_false(exporter.shutdown_during_export)
  assert_eq(exporter.shutdowns, 1)
  assert_true(multi.is_shutdown())
  assert_true(batch.is_shutdown())
}
