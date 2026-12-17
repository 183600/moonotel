///|
struct MultiLateCompletionExporter {
  provider : Ref[@sdk.TracerProviderSdk?]
  multi : Ref[@sdk.MultiSpanProcessor?]
  mut reenter : Bool
  mut shutdowns : Int32
}

///|
pub impl @sdk.SpanExporter for MultiLateCompletionExporter with fn export_spans(
  self,
  spans,
) {
  let _ = spans
  if self.reenter {
    self.reenter = false
    match self.provider.val {
      Some(provider) => provider.shutdown()
      None => ()
    }
    match self.multi.val {
      Some(multi) => multi.shutdown()
      None => ()
    }
  }
  @sdk.ExportSuccess
}

///|
pub impl @sdk.SpanExporter for MultiLateCompletionExporter with fn shutdown(
  self,
) {
  self.shutdowns = self.shutdowns + 1
}

///|
struct MultiLateCompletionTrigger {
  batch : Ref[@sdk.BatchSpanProcessor?]
}

///|
pub impl @sdk.SpanProcessor for MultiLateCompletionTrigger with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiLateCompletionTrigger with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiLateCompletionTrigger with fn force_flush(
  self,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiLateCompletionTrigger with fn shutdown(
  self,
) {
  match self.batch.val {
    Some(batch) => batch.on_end(probe_span("late"))
    None => ()
  }
}

///|
struct MultiLateCompletionSibling {
  shutdowns : Ref[Int32]
}

///|
pub impl @sdk.SpanProcessor for MultiLateCompletionSibling with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiLateCompletionSibling with fn on_end(
  self,
  _data,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiLateCompletionSibling with fn force_flush(
  self,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for MultiLateCompletionSibling with fn shutdown(
  self,
) {
  self.shutdowns.val = self.shutdowns.val + 1
}

///|
test "provider shutdown requested during a multi child shutdown reaches later processors" {
  let exporter : MultiLateCompletionExporter = {
    provider: Ref(None),
    multi: Ref(None),
    reenter: true,
    shutdowns: 0,
  }
  let batch = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=4,
    max_export_batch_size=1,
    flush_interval_millis=0,
  )
  let trigger : MultiLateCompletionTrigger = { batch: Ref(None), }
  let multi = @sdk.MultiSpanProcessor::new(processors=[trigger, batch])
  let sibling : MultiLateCompletionSibling = { shutdowns: Ref(0), }
  let provider = @sdk.TracerProviderSdk::new(
      service_name="multi-late-completion",
    )
    .with_span_processors([multi, sibling])
    .with_sampler(@sdk.Sampler::always_on())
  exporter.provider.val = Some(provider)
  trigger.batch.val = Some(batch)
  multi.shutdown()
  assert_eq(exporter.shutdowns, 1)
  assert_eq(sibling.shutdowns.val, 1)
  assert_true(provider.is_shutdown())
}

///|
test "multi copy shutdown during a marked child export reaches later children" {
  let exporter : MultiLateCompletionExporter = {
    provider: Ref(None),
    multi: Ref(None),
    reenter: true,
    shutdowns: 0,
  }
  let batch = @sdk.BatchSpanProcessor::new(
    exporter,
    max_queue_size=4,
    max_export_batch_size=1,
    flush_interval_millis=0,
  )
  let trigger : MultiLateCompletionTrigger = { batch: Ref(None), }
  let multi = @sdk.MultiSpanProcessor::new(processors=[trigger, batch])
  let extra : MultiLateCompletionSibling = { shutdowns: Ref(0), }
  let copy = multi.with_processor(extra)
  exporter.multi.val = Some(copy)
  trigger.batch.val = Some(batch)
  multi.shutdown()
  assert_eq(exporter.shutdowns, 1)
  assert_eq(extra.shutdowns.val, 1)
  assert_true(multi.is_shutdown())
}
