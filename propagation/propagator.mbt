// Text-map propagators.
//
// A `TextMapPropagator` reads and writes the trace context and baggage of a
// `Context` from and to a text carrier such as HTTP headers or message
// metadata. `TraceContextPropagator` handles the W3C `traceparent` and
// `tracestate` headers, `BaggagePropagator` handles the W3C `baggage` header,
// and `CompositePropagator` runs several propagators in order.
//
// `CompositePropagator::from_env` builds a composite from the standard
// `OTEL_PROPAGATORS` environment variable, mirroring the other `from_env`
// configuration points of the SDK.

// A propagator that injects and extracts a `Context` through a text carrier.

///|
pub(open) trait TextMapPropagator {
  fn inject(Self, @context.Context, TextMapCarrier) -> Unit
  fn extract(Self, TextMapCarrier) -> @context.Context
  // Extract into an existing context, as required by the OpenTelemetry
  // propagator API. Values that cannot be parsed leave the base context
  // unchanged. The default implementation overlays the span and baggage
  // produced by `extract`, so existing custom propagators keep working.
  fn extract_with_context(Self, @context.Context, TextMapCarrier) -> @context.Context = _
  // Header names this propagator may write during injection and read during
  // extraction. Instrumentations can use the list to clear a reused carrier
  // before injecting. The default is empty so existing custom propagators stay
  // source compatible.
  fn fields(Self) -> Array[String] = _
}

///|
impl TextMapPropagator with fn extract_with_context(self, context, carrier) {
  let extracted = self.extract(carrier)
  let mut result = context.with_baggage_from(extracted)
  match extracted.span_context() {
    Some(sc) =>
      // A custom propagator can represent a failed parse with an invalid
      // span context; never let that mask the base context's span. A context
      // whose aliased IDs were zeroed after construction is invalid in the
      // same way even though its snapshotted validity flag still reads true.
      // Revalidate the serialized bytes, not the raw elements: the serializer
      // keeps only the low nibble of an out-of-range value, so nonzero raw
      // elements can still serialize to an all-zero ID.
      if sc.is_valid() &&
        has_nonzero_serialized_byte(sc.trace_id_view(), 16) &&
        has_nonzero_serialized_byte(sc.span_id_view(), 8) {
        result = result.with_span(sc)
      }
    None => ()
  }
  result
}

///|
impl TextMapPropagator with fn fields(self) {
  let _ = self
  []
}

// The W3C Trace Context propagator, handling `traceparent` and `tracestate`.

///|
pub struct TraceContextPropagator {}

// Create a W3C Trace Context propagator.

///|
pub fn TraceContextPropagator::new() -> TraceContextPropagator {
  TraceContextPropagator::{ }
}

///|
pub impl TextMapPropagator for TraceContextPropagator with fn inject(
  self,
  context,
  carrier,
) {
  let _ = self
  match context.span_context() {
    Some(sc) =>
      if sc.is_valid() {
        inject(sc, carrier)
      } else {
        remove_trace_context(carrier)
      }
    None => remove_trace_context(carrier)
  }
}

///|
pub impl TextMapPropagator for TraceContextPropagator with fn extract(
  self,
  carrier,
) {
  let _ = self
  match extract(carrier) {
    Some(sc) => @context.Context::root().with_span(sc)
    None => @context.Context::root()
  }
}

///|
pub impl TextMapPropagator for TraceContextPropagator with fn fields(self) {
  let _ = self
  [traceparent_header_name(), tracestate_header_name()]
}

///|
pub extend TraceContextPropagator with TextMapPropagator::{
  inject,
  extract,
  extract_with_context,
  fields,
}

// The W3C Baggage propagator, handling the `baggage` header.

///|
pub struct BaggagePropagator {}

// Create a W3C Baggage propagator.

///|
pub fn BaggagePropagator::new() -> BaggagePropagator {
  BaggagePropagator::{ }
}

///|
pub impl TextMapPropagator for BaggagePropagator with fn inject(
  self,
  context,
  carrier,
) {
  let _ = self
  inject_baggage(context, carrier)
}

///|
pub impl TextMapPropagator for BaggagePropagator with fn extract(self, carrier) {
  let _ = self
  extract_baggage_context(carrier)
}

///|
pub impl TextMapPropagator for BaggagePropagator with fn fields(self) {
  let _ = self
  [baggage_header_name()]
}

///|
pub extend BaggagePropagator with TextMapPropagator::{
  inject,
  extract,
  extract_with_context,
  fields,
}

// A propagator that runs a list of propagators in order. Injection writes
// with every member in list order; extraction folds the contexts returned by
// every member into one context (later members win for the same key).

///|
pub struct CompositePropagator {
  propagators : Array[&TextMapPropagator]
}

// Create a composite propagator from the given members. The array is stored
// as given; callers must not mutate it afterwards.

///|
pub fn CompositePropagator::new(
  propagators : Array[&TextMapPropagator],
) -> CompositePropagator {
  { propagators, }
}

// Number of member propagators.

///|
pub fn CompositePropagator::length(self : CompositePropagator) -> Int32 {
  self.propagators.length()
}

///|
pub impl TextMapPropagator for CompositePropagator with fn inject(
  self,
  context,
  carrier,
) {
  for propagator in self.propagators {
    propagator.inject(context, carrier)
  }
}

///|
pub impl TextMapPropagator for CompositePropagator with fn extract(
  self,
  carrier,
) {
  self.extract_with_context(@context.Context::root(), carrier)
}

///|
pub impl TextMapPropagator for CompositePropagator with fn extract_with_context(
  self,
  context,
  carrier,
) {
  let mut context = context
  for propagator in self.propagators {
    // Each propagator derives its result from the context returned by the
    // previous one, so earlier values survive and later propagators can
    // override them (or hide them with a baggage removal marker).
    context = propagator.extract_with_context(context, carrier)
  }
  context
}

///|
pub impl TextMapPropagator for CompositePropagator with fn fields(self) {
  let fields : Array[String] = []
  for propagator in self.propagators {
    for field in propagator.fields() {
      let mut seen = false
      for existing in fields {
        if ascii_case_insensitive_equal(existing, field) {
          seen = true
          break
        }
      }
      if !seen {
        fields.push(field)
      }
    }
  }
  fields
}

///|
pub extend CompositePropagator with TextMapPropagator::{
  inject,
  extract,
  extract_with_context,
  fields,
}

// The default propagator set selected when `OTEL_PROPAGATORS` is unset, blank
// or contains only unsupported names.

///|
fn default_propagators() -> Array[&TextMapPropagator] {
  let propagators : Array[&TextMapPropagator] = []
  let trace_context : &TextMapPropagator = TraceContextPropagator::new()
  propagators.push(trace_context)
  let baggage : &TextMapPropagator = BaggagePropagator::new()
  propagators.push(baggage)
  propagators
}

// Build a composite propagator from `OTEL_PROPAGATORS`, a comma-separated
// list of propagator names. Unset or blank values select the default
// `tracecontext,baggage`; `none` disables propagation; unknown names are
// ignored. When every provided name is unknown, the default is used as well,
// so a typo cannot silently disable propagation. Names are matched
// case-insensitively and duplicate propagators are registered only once.
// `none` disables propagation no matter where it appears in the list.

///|
pub fn CompositePropagator::from_env() -> CompositePropagator {
  let names : Array[String] = []
  match @env.get_env_var("OTEL_PROPAGATORS") {
    Some(value) =>
      for item in value.split(",") {
        let name = item.trim().to_lower().to_owned()
        if name != "" {
          names.push(name)
        }
      }
    None => ()
  }
  if names.length() == 0 {
    return CompositePropagator::new(default_propagators())
  }
  let propagators : Array[&TextMapPropagator] = []
  let mut has_trace_context = false
  let mut has_baggage = false
  for name in names {
    match name {
      "none" => return CompositePropagator::new([])
      "tracecontext" =>
        if !has_trace_context {
          has_trace_context = true
          let created : &TextMapPropagator = TraceContextPropagator::new()
          propagators.push(created)
        }
      "baggage" =>
        if !has_baggage {
          has_baggage = true
          let created : &TextMapPropagator = BaggagePropagator::new()
          propagators.push(created)
        }
      _ => ()
    }
  }
  if propagators.length() == 0 {
    // The variable held only unsupported names (for example `b3`). Treat the
    // setting as invalid and keep the documented default instead of silently
    // disabling all propagation.
    return CompositePropagator::new(default_propagators())
  }
  CompositePropagator::new(propagators)
}

// Process-wide propagator installed with `set_global_propagator`. The default
// propagator is stored in the same slot.

///|
let global_propagator_slot : Ref[&TextMapPropagator?] = Ref(None)

// Install a process-wide `TextMapPropagator`. Instrumentations resolve the
// propagator they use through `global_propagator`, so this is the one place to
// change how context crosses process boundaries. The installed propagator
// takes precedence over `OTEL_PROPAGATORS` until `reset_global_propagator` is
// called.

///|
pub fn set_global_propagator(propagator : &TextMapPropagator) -> Unit {
  global_propagator_slot.val = Some(propagator)
}

// The process-wide `TextMapPropagator`. When none has been installed the
// composite selected by `OTEL_PROPAGATORS` (`tracecontext,baggage` by default)
// is built on first use.

///|
pub fn global_propagator() -> &TextMapPropagator {
  match global_propagator_slot.val {
    Some(propagator) => propagator
    None => {
      let propagator : &TextMapPropagator = CompositePropagator::from_env()
      global_propagator_slot.val = Some(propagator)
      propagator
    }
  }
}

// Forget the installed or default propagator so that the next
// `global_propagator` call reads `OTEL_PROPAGATORS` again. Intended for tests
// and for processes that re-initialize their configuration.

///|
pub fn reset_global_propagator() -> Unit {
  global_propagator_slot.val = None
}
