// Context-level propagation.
//
// A carrier usually transports the W3C trace context together with W3C
// baggage, so instrumentations need a single call that reads or writes both.
// `inject_context` and `extract_context` are those entry points; they compose
// the `traceparent`/`tracestate` propagator with the `baggage` propagator.

// Inject the trace context and the baggage carried by `context` into
// `carrier`. A context without a valid span propagates only its baggage; any
// stale trace headers left in a reused carrier are removed.

///|
pub fn inject_context(
  context : @context.Context,
  carrier : TextMapCarrier,
) -> Unit {
  match context.span_context() {
    Some(sc) =>
      if sc.is_valid() {
        inject(sc, carrier)
      } else {
        remove_trace_context(carrier)
      }
    None => remove_trace_context(carrier)
  }
  inject_baggage(context, carrier)
}

// Extract a context from `carrier`: the W3C trace context when present and
// valid, plus every valid baggage member. Returns the root context when the
// carrier carries neither.

///|
pub fn extract_context(carrier : TextMapCarrier) -> @context.Context {
  extract_context_with(@context.Context::root(), carrier)
}

// Extract a context from `carrier` into the existing `context`, as required by
// the OpenTelemetry propagator API. Valid carrier values override values in
// `context`; a missing or invalid value leaves the existing one untouched.

///|
pub fn extract_context_with(
  context : @context.Context,
  carrier : TextMapCarrier,
) -> @context.Context {
  let mut context = context.with_baggage_from(extract_baggage_context(carrier))
  match extract(carrier) {
    Some(sc) => context = context.with_span(sc)
    None => ()
  }
  context
}
