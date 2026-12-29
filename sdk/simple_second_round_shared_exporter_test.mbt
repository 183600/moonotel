///|
struct SimpleSecondRoundSharedExporter {
  exported : Ref[Array[String]]
  shutdowns : Ref[Int32]
  mut closed : Bool
}

///|
pub impl @sdk.SpanExporter for SimpleSecondRoundSharedExporter with fn export_spans(
  self,
  spans,
) {
  if self.closed {
    return @sdk.ExportFailure("closed")
  }
  for span in spans {
    self.exported.val.push(span.name)
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for SimpleSecondRoundSharedExporter with fn shutdown(
  self,
) {
  self.closed = true
  self.shutdowns.val = self.shutdowns.val + 1
}

///|
fn simple_second_round_scenario(shutdown_directly : Bool) -> Unit raise {
  let exporter : SimpleSecondRoundSharedExporter = {
    exported: Ref([]),
    shutdowns: Ref(0),
    closed: false,
  }
  let simple = @sdk.SimpleSpanProcessor::new(exporter)
  let batch = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=8,
    max_export_batch_size=8,
    flush_interval_millis=1000000,
  )
  let first = @sdk.TracerProviderSdk::new(service_name="p1")
    .with_span_processor(simple)
    .with_sampler(@sdk.Sampler::always_on())
  let second = @sdk.TracerProviderSdk::new(service_name="p2")
    .with_span_processors([simple, batch])
    .with_sampler(@sdk.Sampler::always_on())
  simple.set_shutdown_completion(() => first.shutdown())
  simple.set_shutdown_completion(() => second.shutdown())
  simple.set_shutdown_completion(() => batch.on_end(probe_span("late")))
  if shutdown_directly {
    simple.shutdown()
  } else {
    simple.force_flush()
  }
  assert_eq(exporter.exported.val, ["late"])
  assert_eq(exporter.shutdowns.val, 2)
  assert_true(first.is_shutdown())
  assert_true(second.is_shutdown())
  assert_true(simple.is_shutdown())
  assert_true(batch.is_shutdown())
}

///|
test "simple direct shutdown keeps shared exporter open across completion rounds" {
  simple_second_round_scenario(true)
}

///|
test "simple force flush keeps shared exporter open across completion rounds" {
  simple_second_round_scenario(false)
}
