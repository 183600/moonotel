// OnEnding runs after the end timestamp is known and before the span is
// frozen. The span stays mutable, every OnEnding callback runs before any
// OnEnd callback, and a reentrant End from a callback is ignored.

///|
fn on_ending_bool_text(value : Bool) -> String {
  if value {
    "yes"
  } else {
    "no"
  }
}

///|
struct OnEndingProbe {
  id : String
  log : Ref[Array[String]]
}

///|
pub impl @sdk.SpanProcessor for OnEndingProbe with fn on_start(self, span) {
  self.log.val.push(self.id + ":start:" + span.name())
}

///|
pub impl @sdk.SpanProcessor for OnEndingProbe with fn on_ending(self, span) {
  if span.is_ended() {
    self.log.val.push(self.id + ":ending-saw-ended")
  }
  if !span.is_recording() {
    self.log.val.push(self.id + ":ending-saw-not-recording")
  }
  if span.end_time_unix_nano() != 424242L {
    self.log.val.push(self.id + ":ending-saw-bad-time")
  }
  self.log.val.push(self.id + ":ending:" + span.name())
  span.update_name("renamed")
  span.set_string_attribute("from_" + self.id, "yes")
  span.add_event("event-" + self.id)
}

///|
pub impl @sdk.SpanProcessor for OnEndingProbe with fn on_end(self, data) {
  let has_attribute = data.attributes.get("from_" + self.id) ==
    Some(@sdk.StringValue("yes"))
  self.log.val.push(
    self.id +
    ":end:" +
    data.name +
    ":attribute=" +
    on_ending_bool_text(has_attribute) +
    ":events=" +
    data.events.length().to_string(),
  )
}

///|
pub impl @sdk.SpanProcessor for OnEndingProbe with fn force_flush(self) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for OnEndingProbe with fn shutdown(self) {
  let _ = self
}

///|
pub extend OnEndingProbe with @sdk.SpanProcessor::{
  on_start,
  on_ending,
  on_end,
  force_flush,
  shutdown,
}

///|
test "on_ending_runs_before_on_end_and_can_mutate_the_span" {
  let log : Ref[Array[String]] = Ref([])
  let first : OnEndingProbe = { id: "a", log, }
  let second : OnEndingProbe = { id: "b", log, }
  let provider = @sdk.TracerProviderSdk::new(service_name="on-ending")
    .with_span_processors([first, second])
    .with_sampler(@sdk.Sampler::always_on())
  let span = provider.get_tracer("on-ending").start_root_span("root")
  span.end(end_time_unix_nano=424242L)
  assert_eq(log.val, [
    "a:start:root", "b:start:root", "a:ending:root", "b:ending:renamed", "a:end:renamed:attribute=yes:events=2",
    "b:end:renamed:attribute=yes:events=2",
  ])
  assert_eq(span.name(), "renamed")
  assert_eq(span.end_time_unix_nano(), 424242L)
  assert_true(span.is_ended())
  assert_eq(span.attributes().get("from_a"), Some(@sdk.StringValue("yes")))
  assert_eq(span.attributes().get("from_b"), Some(@sdk.StringValue("yes")))
  assert_eq(span.events().length(), 2)
}

///|
test "on_ending_is_not_called_for_non_recording_spans" {
  let log : Ref[Array[String]] = Ref([])
  let probe : OnEndingProbe = { id: "dropped", log, }
  let provider = @sdk.TracerProviderSdk::new(service_name="on-ending-dropped")
    .with_span_processor(probe)
    .with_sampler(@sdk.Sampler::always_off())
  let span = provider.get_tracer("on-ending-dropped").start_root_span("root")
  span.end()
  assert_false(span.is_recording())
  assert_true(span.is_ended())
  assert_eq(log.val, [])
}

///|
struct OnEndingReentrantProbe {
  log : Ref[Array[String]]
}

///|
pub impl @sdk.SpanProcessor for OnEndingReentrantProbe with fn on_start(
  self,
  _span,
) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for OnEndingReentrantProbe with fn on_ending(
  self,
  span,
) {
  self.log.val.push("ending")
  span.end()
  self.log.val.push("after-reentrant-end")
  span.set_string_attribute("after_reentrant", "yes")
}

///|
pub impl @sdk.SpanProcessor for OnEndingReentrantProbe with fn on_end(
  self,
  data,
) {
  let has_attribute = data.attributes.get("after_reentrant") ==
    Some(@sdk.StringValue("yes"))
  self.log.val.push(
    "end:" + data.name + ":attribute=" + on_ending_bool_text(has_attribute),
  )
}

///|
pub impl @sdk.SpanProcessor for OnEndingReentrantProbe with fn force_flush(self) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for OnEndingReentrantProbe with fn shutdown(self) {
  let _ = self
}

///|
pub extend OnEndingReentrantProbe with @sdk.SpanProcessor::{
  on_start,
  on_ending,
  on_end,
  force_flush,
  shutdown,
}

///|
test "on_ending_ignores_a_reentrant_end_call" {
  let log : Ref[Array[String]] = Ref([])
  let probe : OnEndingReentrantProbe = { log, }
  let provider = @sdk.TracerProviderSdk::new(service_name="on-ending-reentrant")
    .with_span_processor(probe)
    .with_sampler(@sdk.Sampler::always_on())
  provider.get_tracer("on-ending-reentrant").start_root_span("root").end()
  assert_eq(log.val, ["ending", "after-reentrant-end", "end:root:attribute=yes"])
}

///|
struct OnEndingLogProbe {
  id : String
  log : Ref[Array[String]]
}

///|
pub impl @sdk.SpanProcessor for OnEndingLogProbe with fn on_start(self, _span) {
  self.log.val.push(self.id + ":start")
}

///|
pub impl @sdk.SpanProcessor for OnEndingLogProbe with fn on_ending(self, _span) {
  self.log.val.push(self.id + ":ending")
}

///|
pub impl @sdk.SpanProcessor for OnEndingLogProbe with fn on_end(self, _data) {
  self.log.val.push(self.id + ":end")
}

///|
pub impl @sdk.SpanProcessor for OnEndingLogProbe with fn force_flush(self) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for OnEndingLogProbe with fn shutdown(self) {
  let _ = self
}

///|
pub extend OnEndingLogProbe with @sdk.SpanProcessor::{
  on_start,
  on_ending,
  on_end,
  force_flush,
  shutdown,
}

///|
test "multi_span_processor_forwards_on_ending_once_per_child" {
  let log : Ref[Array[String]] = Ref([])
  let first = OnEndingLogProbe::{ id: "first", log, }
  let second = OnEndingLogProbe::{ id: "second", log, }
  let first_ref : &@sdk.SpanProcessor = first
  let second_ref : &@sdk.SpanProcessor = second
  let multi = @sdk.MultiSpanProcessor::new(processors=[
    first_ref, second_ref, first_ref, second_ref,
  ])
  let provider = @sdk.TracerProviderSdk::new(service_name="on-ending-multi")
    .with_span_processor(multi)
    .with_sampler(@sdk.Sampler::always_on())
  provider.get_tracer("on-ending-multi").start_root_span("root").end()
  assert_eq(log.val, [
    "first:start", "second:start", "first:ending", "second:ending", "first:end",
    "second:end",
  ])
}

///|
fn on_ending_log_contains(log : Array[String], needle : String) -> Bool {
  for line in log {
    if line == needle {
      return true
    }
  }
  false
}

///|
struct OnEndingShutdownProbe {
  id : String
  log : Ref[Array[String]]
  provider : Ref[@sdk.TracerProviderSdk?]
}

///|
pub impl @sdk.SpanProcessor for OnEndingShutdownProbe with fn on_start(
  self,
  _span,
) {
  self.log.val.push(self.id + ":start")
}

///|
pub impl @sdk.SpanProcessor for OnEndingShutdownProbe with fn on_ending(
  self,
  _span,
) {
  self.log.val.push(self.id + ":ending")
  if self.id == "trigger" {
    match self.provider.val {
      Some(provider) => provider.shutdown()
      None => ()
    }
  }
}

///|
pub impl @sdk.SpanProcessor for OnEndingShutdownProbe with fn on_end(
  self,
  _data,
) {
  self.log.val.push(self.id + ":end")
}

///|
pub impl @sdk.SpanProcessor for OnEndingShutdownProbe with fn force_flush(self) {
  let _ = self
}

///|
pub impl @sdk.SpanProcessor for OnEndingShutdownProbe with fn shutdown(self) {
  self.log.val.push(self.id + ":shutdown")
}

///|
pub extend OnEndingShutdownProbe with @sdk.SpanProcessor::{
  on_start,
  on_ending,
  on_end,
  force_flush,
  shutdown,
}

///|
test "on_ending_stops_remaining_callbacks_after_a_reentrant_shutdown" {
  let log : Ref[Array[String]] = Ref([])
  let provider_ref : Ref[@sdk.TracerProviderSdk?] = Ref(None)
  let trigger = OnEndingShutdownProbe::{
    id: "trigger",
    log,
    provider: provider_ref,
  }
  let sibling = OnEndingShutdownProbe::{
    id: "sibling",
    log,
    provider: provider_ref,
  }
  let provider = @sdk.TracerProviderSdk::new(service_name="on-ending-shutdown")
    .with_span_processors([trigger, sibling])
    .with_sampler(@sdk.Sampler::always_on())
  provider_ref.val = Some(provider)
  let span = provider.get_tracer("on-ending-shutdown").start_root_span("root")
  span.end()
  assert_true(span.is_ended())
  assert_eq(log.val, [
    "trigger:start", "sibling:start", "trigger:ending", "trigger:shutdown", "sibling:shutdown",
  ])
  assert_false(on_ending_log_contains(log.val, "sibling:ending"))
  assert_false(on_ending_log_contains(log.val, "trigger:end"))
  assert_false(on_ending_log_contains(log.val, "sibling:end"))
}

///|
test "multi_span_processor_on_ending_stops_after_a_reentrant_shutdown" {
  let log : Ref[Array[String]] = Ref([])
  let provider_ref : Ref[@sdk.TracerProviderSdk?] = Ref(None)
  let trigger = OnEndingShutdownProbe::{
    id: "trigger",
    log,
    provider: provider_ref,
  }
  let sibling = OnEndingShutdownProbe::{
    id: "sibling",
    log,
    provider: provider_ref,
  }
  let trigger_ref : &@sdk.SpanProcessor = trigger
  let sibling_ref : &@sdk.SpanProcessor = sibling
  let multi = @sdk.MultiSpanProcessor::new(processors=[trigger_ref, sibling_ref])
  let provider = @sdk.TracerProviderSdk::new(
      service_name="on-ending-multi-shutdown",
    )
    .with_span_processor(multi)
    .with_sampler(@sdk.Sampler::always_on())
  provider_ref.val = Some(provider)
  let span = provider
    .get_tracer("on-ending-multi-shutdown")
    .start_root_span("root")
  span.end()
  assert_true(span.is_ended())
  assert_eq(log.val, [
    "trigger:start", "sibling:start", "trigger:ending", "trigger:shutdown", "sibling:shutdown",
  ])
  assert_false(on_ending_log_contains(log.val, "sibling:ending"))
  assert_false(on_ending_log_contains(log.val, "trigger:end"))
  assert_false(on_ending_log_contains(log.val, "sibling:end"))
}
