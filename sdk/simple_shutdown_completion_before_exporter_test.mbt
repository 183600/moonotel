// A direct processor shutdown requested from an exporter callback must run a
// provider shutdown completion that was registered by the same callback
// before closing an exporter shared with another processor.

///|
struct SimpleShutdownCompletionExporter {
  provider : Ref[@sdk.TracerProviderSdk?]
  processor : Ref[&@sdk.SpanProcessor?]
  exported : Ref[Array[String]]
  mut reenter : Bool
  mut reenter_flush : Bool
  mut closed : Bool
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanExporter for SimpleShutdownCompletionExporter with fn export_spans(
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
    match self.provider.val {
      Some(provider) => provider.shutdown()
      None => ()
    }
    match self.processor.val {
      Some(processor) => processor.shutdown()
      None => ()
    }
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for SimpleShutdownCompletionExporter with fn force_flush(
  self,
) {
  if self.reenter_flush {
    self.reenter_flush = false
    match self.provider.val {
      Some(provider) => provider.shutdown()
      None => ()
    }
    match self.processor.val {
      Some(processor) => processor.shutdown()
      None => ()
    }
  }
}

///|
pub impl @sdk.SpanExporter for SimpleShutdownCompletionExporter with fn shutdown(
  self,
) {
  self.closed = true
  self.shutdowns = self.shutdowns + 1
}

///|
test "simple direct shutdown runs pending provider completion before closing the exporter" {
  let exporter : SimpleShutdownCompletionExporter = {
    provider: Ref(None),
    processor: Ref(None),
    exported: Ref([]),
    reenter: true,
    reenter_flush: false,
    closed: false,
    shutdowns: 0,
  }
  let simple = @sdk.SimpleSpanProcessor::new(exporter)
  let batch = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=8,
    flush_interval_millis=1000000,
  )
  let provider = @sdk.TracerProviderSdk::new(
      service_name="simple-completion-before-close",
    )
    .with_span_processors([simple, batch])
    .with_sampler(@sdk.Sampler::always_on())
  exporter.provider.val = Some(provider)
  exporter.processor.val = Some(simple)
  batch.on_end(probe_span("later"))
  simple.on_end(probe_span("trigger"))
  assert_eq(exporter.exported.val, ["trigger", "later"])
  assert_true(exporter.closed)
  assert_eq(exporter.shutdowns, 2)
  assert_true(simple.is_shutdown())
  assert_true(batch.is_shutdown())
  assert_true(provider.is_shutdown())
}

///|
test "simple force flush runs pending provider completion before closing the exporter" {
  let exporter : SimpleShutdownCompletionExporter = {
    provider: Ref(None),
    processor: Ref(None),
    exported: Ref([]),
    reenter: false,
    reenter_flush: true,
    closed: false,
    shutdowns: 0,
  }
  let simple = @sdk.SimpleSpanProcessor::new(exporter)
  let batch = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=8,
    flush_interval_millis=1000000,
  )
  let provider = @sdk.TracerProviderSdk::new(
      service_name="simple-flush-completion-before-close",
    )
    .with_span_processors([simple, batch])
    .with_sampler(@sdk.Sampler::always_on())
  exporter.provider.val = Some(provider)
  exporter.processor.val = Some(simple)
  batch.on_end(probe_span("later"))
  simple.force_flush()
  assert_eq(exporter.exported.val, ["later"])
  assert_true(exporter.closed)
  assert_eq(exporter.shutdowns, 2)
  assert_true(simple.is_shutdown())
  assert_true(batch.is_shutdown())
  assert_true(provider.is_shutdown())
}
