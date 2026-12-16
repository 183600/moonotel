///|
struct MultiProviderDrainExporter {
  processor : Ref[&@sdk.SpanProcessor?]
  exported : Ref[Array[String]]
  mut reenter : Bool
  mut closed : Bool
}

///|
pub impl @sdk.SpanExporter for MultiProviderDrainExporter with fn export_spans(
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
    match self.processor.val {
      Some(processor) => processor.shutdown()
      None => ()
    }
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for MultiProviderDrainExporter with fn shutdown(self) {
  self.closed = true
}

///|
test "provider_shutdown_drains_multi_children_before_closing_shared_exporter" {
  let exporter : MultiProviderDrainExporter = {
    processor: Ref(None),
    exported: Ref([]),
    reenter: true,
    closed: false,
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
  exporter.processor.val = Some(first)
  let multi = @sdk.MultiSpanProcessor::new(processors=[first, second])
  let provider = @sdk.TracerProviderSdk::new(
      service_name="multi-provider-drain-ownership",
    )
    .with_span_processor(multi)
    .with_sampler(@sdk.Sampler::always_on())
  first.on_end(probe_span("first-span"))
  second.on_end(probe_span("second-span"))
  provider.shutdown()
  assert_eq(exporter.exported.val, ["first-span", "second-span"])
  assert_true(exporter.closed)
  assert_true(provider.is_shutdown())
  assert_true(multi.is_shutdown())
  assert_true(first.is_shutdown())
  assert_true(second.is_shutdown())
}
