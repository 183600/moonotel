// Sampling decisions and the built-in samplers.
//
// A sampler decides, for every new span, whether the span is recorded
// (attributes/events are kept) and sampled (the span is exported and the
// sampled flag is propagated downstream).

// Result of a sampling decision.

///|
#derive(Eq, @debug.Debug)
pub(all) struct SamplingDecision {
  is_recorded : Bool
  is_sampled : Bool
}

// Record and export the span (RECORD_AND_SAMPLE)

///|
pub fn sampling_decision_record_and_sample() -> SamplingDecision {
  { is_recorded: true, is_sampled: true, }
}

// Record locally but do not export (RECORD_ONLY)

///|
pub fn sampling_decision_record_only() -> SamplingDecision {
  { is_recorded: true, is_sampled: false, }
}

// Do not record and do not export (DROP)

///|
pub fn sampling_decision_drop() -> SamplingDecision {
  { is_recorded: false, is_sampled: false, }
}

// A sampling decision together with annotations the sampler wants to attach to
// the new span. Explicit attributes passed to span creation are recorded first,
// so they win on a duplicate key and are never displaced by annotations when
// the span attribute count limit is reached. A `None` `tracestate` preserves
// the parent's tracestate; `Some(value)` replaces it, and `Some("")` clears it.
// This matches the OpenTelemetry sampling result, where built-in samplers
// normally return the tracestate they received.

///|
pub(all) struct SamplingResult {
  decision : SamplingDecision
  attributes : Map[String, AttributeValue]
  tracestate : String?
}

// Build a sampling result. When `tracestate` is omitted the parent's
// tracestate is preserved; pass an empty string to clear it.

///|
pub fn sampling_result(
  decision : SamplingDecision,
  attributes? : Map[String, AttributeValue],
  tracestate? : String,
) -> SamplingResult {
  {
    decision,
    attributes: match attributes {
      Some(values) => values
      None => Map([])
    },
    tracestate,
  }
}

// Return a copy of this result with the given attributes. Explicit attributes
// passed to span creation are recorded first, so they win on a duplicate key
// and are never displaced by annotations when the span attribute count limit is
// reached.

///|
pub fn SamplingResult::with_attributes(
  self : SamplingResult,
  attributes : Map[String, AttributeValue],
) -> SamplingResult {
  { ..self, attributes, }
}

// Return a copy of this result that replaces the parent's tracestate. An empty
// string clears the tracestate.

///|
pub fn SamplingResult::with_tracestate(
  self : SamplingResult,
  tracestate : String,
) -> SamplingResult {
  { ..self, tracestate: Some(tracestate), }
}

// Compose the trace ID's rightmost 8 bytes into an unsigned 64-bit integer.
// This is the value used by ratio-based sampling. W3C Trace Context Level 2
// only guarantees randomness in the rightmost bytes, so the decision ignores a
// timestamp or other structured prefix. Other OpenTelemetry SDKs also use the
// rightmost 8 bytes, which keeps decisions consistent in practice even though
// the specification does not mandate the algorithm.

///|
fn trace_id_fraction(trace_id : Array[Int32]) -> UInt64 {
  let len = trace_id.length()
  let n = if len < 8 { len } else { 8 }
  // An 8-byte suffix has an unrolled fast path.
  if n == 8 {
    let start = len - 8
    let b0 = serialized_id_byte(trace_id.unsafe_get(start)).to_uint64()
    let b1 = serialized_id_byte(trace_id.unsafe_get(start + 1)).to_uint64()
    let b2 = serialized_id_byte(trace_id.unsafe_get(start + 2)).to_uint64()
    let b3 = serialized_id_byte(trace_id.unsafe_get(start + 3)).to_uint64()
    let b4 = serialized_id_byte(trace_id.unsafe_get(start + 4)).to_uint64()
    let b5 = serialized_id_byte(trace_id.unsafe_get(start + 5)).to_uint64()
    let b6 = serialized_id_byte(trace_id.unsafe_get(start + 6)).to_uint64()
    let b7 = serialized_id_byte(trace_id.unsafe_get(start + 7)).to_uint64()
    (b0 << 56) |
    (b1 << 48) |
    (b2 << 40) |
    (b3 << 32) |
    (b4 << 24) |
    (b5 << 16) |
    (b6 << 8) |
    b7
  } else {
    // A short (malformed) trace ID still has a deterministic decision: its
    // bytes are the rightmost bytes of the 8-byte suffix and the missing
    // leading bytes are zero, so every length is sampled like the equivalent
    // zero-padded ID.
    let mut value : UInt64 = 0
    let mut i = 0
    while i < n {
      value = (value << 8) |
        serialized_id_byte(trace_id.unsafe_get(i)).to_uint64()
      i = i + 1
    }
    value
  }
}

// The threshold is `ratio * 2^63` and the trace ID is shifted right by one bit
// before the comparison, keeping the arithmetic within the 63 bits of integer
// precision of a double. This follows the common OpenTelemetry ratio-sampling
// layout, so decisions usually agree with other SDKs for the same trace ID.

///|
fn ratio_threshold(ratio : Double) -> UInt64 {
  (ratio * 9223372036854775808.0).to_uint64()
}

// Everything a sampler may inspect when deciding whether to record and
// export a span. Following the OpenTelemetry specification, the sampling
// decision can depend on the parent, the trace ID, the span name and kind,
// and the attributes and links passed at span creation.

///|
pub(all) struct SamplingParameters {
  parent : @api.SpanContext?
  trace_id : Array[Int32]
  name : String
  kind : @api.SpanKind
  attributes : Map[String, AttributeValue]
  links : Array[SpanLink]
}

// A Sampler turns sampling parameters into a decision and carries a
// human-readable description of its configuration.

///|
pub struct Sampler {
  description : String
  sample_result : (SamplingParameters) -> SamplingResult
  on_shutdown : Ref[() -> Unit]
  shutdown_called : Ref[Bool]
  priv shutdown_for : (SamplingParameters) -> Bool
  priv is_shutdown : () -> Bool
}

// Build a sampler from a description and a sampling function. The function is
// called with the parent, trace ID, name, kind, attributes and links of every
// new span, so samplers can implement attribute- or route-based policies.
// This constructor cannot attach annotations; use `Sampler::new_result` for a
// sampler that also returns span attributes or a tracestate.

///|
pub fn Sampler::new(
  description : String,
  sample : (SamplingParameters) -> SamplingDecision,
) -> Sampler {
  Sampler::new_result(description, fn(parameters) {
    sampling_result(sample(parameters))
  })
}

// Build a sampler whose function returns a full sampling result, including
// attributes to add to the span and an optional replacement tracestate.

///|
pub fn Sampler::new_result(
  description : String,
  sample : (SamplingParameters) -> SamplingResult,
) -> Sampler {
  let shutdown_called = Ref(false)
  {
    description,
    sample_result: sample,
    on_shutdown: Ref(fn() {  }),
    shutdown_called,
    shutdown_for: fn(_parameters) { shutdown_called.val },
    is_shutdown: fn() { shutdown_called.val },
  }
}

// Attach a shutdown callback to a sampler. The callback runs at most once when
// `Sampler::shutdown` or the owning `TracerProviderSdk::shutdown` is called.
// If the sampler has already shut down, the callback runs immediately so late
// registrations can still release their resources. Composite samplers forward
// the call to their delegates.

///|
pub fn Sampler::with_shutdown(
  self : Sampler,
  on_shutdown : () -> Unit,
) -> Sampler {
  if (self.is_shutdown)() {
    on_shutdown()
  } else {
    let previous = self.on_shutdown.val
    self.on_shutdown.val = fn() {
      previous()
      on_shutdown()
    }
  }
  self
}

// Release any resource held by a sampler. Calls after the first are no-ops,
// including on copies of the same sampler. Following the OpenTelemetry
// specification, a shut-down sampler drops every further sampling request.

///|
pub fn Sampler::shutdown(self : Sampler) -> Unit {
  if !self.shutdown_called.val {
    self.shutdown_called.val = true
    (self.on_shutdown.val)()
  }
}

// The description of this sampler, following the format required by the
// OpenTelemetry specification (e.g. `AlwaysOnSampler`,
// `TraceIdRatioBased{0.5}`).

///|
pub fn Sampler::description(self : Sampler) -> String {
  self.description
}

// Always sample every span.

///|
pub fn Sampler::always_on() -> Sampler {
  Sampler::new("AlwaysOnSampler", fn(_parameters) {
    sampling_decision_record_and_sample()
  })
}

// Never sample any span.

///|
pub fn Sampler::always_off() -> Sampler {
  Sampler::new("AlwaysOffSampler", fn(_parameters) { sampling_decision_drop() })
}

// Record every span locally but never sample (never export).

///|
pub fn Sampler::record_only() -> Sampler {
  Sampler::new("RecordOnlySampler", fn(_parameters) {
    sampling_decision_record_only()
  })
}

// Wrap `root` so that every span it would drop is still recorded. Following the
// OpenTelemetry `AlwaysRecord` decorator, a `DROP` decision becomes
// `RECORD_ONLY`, while every other decision is returned unchanged. This lets
// processors observe all spans without exporting the unsampled ones.

///|
pub fn Sampler::always_record(root : Sampler) -> Sampler {
  let shutdown_called = Ref(false)
  {
    description: "AlwaysRecord{" + root.description() + "}",
    sample_result: fn(parameters) {
      if shutdown_called.val || (root.shutdown_for)(parameters) {
        sampling_result(sampling_decision_drop())
      } else {
        let result = root.should_sample_result_parameters(parameters)
        if !result.decision.is_recorded && !result.decision.is_sampled {
          { ..result, decision: sampling_decision_record_only(), }
        } else {
          result
        }
      }
    },
    on_shutdown: Ref(fn() { root.shutdown() }),
    shutdown_called,
    shutdown_for: fn(parameters) {
      shutdown_called.val || (root.shutdown_for)(parameters)
    },
    is_shutdown: fn() { shutdown_called.val || (root.is_shutdown)() },
  }
}

// Sample a deterministic fraction of traces based on the trace ID.
// `ratio` is clamped into `[0..1]`: values <= 0 (and -Infinity) never sample,
// values >= 1 (and +Infinity) always sample, and NaN behaves like 1.0,
// matching the environment-variable path. The description keeps the
// `TraceIdRatioBased` identity of the sampler, as required by the
// specification.

///|
pub fn Sampler::trace_id_ratio_based(ratio : Double) -> Sampler {
  let clamped = if ratio.is_nan() {
    1.0
  } else if ratio < 0.0 {
    0.0
  } else if ratio > 1.0 {
    1.0
  } else {
    ratio
  }
  let threshold = ratio_threshold(clamped)
  Sampler::new("TraceIdRatioBased{" + clamped.to_string() + "}", fn(
    parameters,
  ) {
    if trace_id_fraction(parameters.trace_id) >> 1 < threshold {
      sampling_decision_record_and_sample()
    } else {
      sampling_decision_drop()
    }
  })
}

// Delegate to `root` only when there is no valid parent; otherwise delegate
// to the sampler selected by the parent's origin and sampled flag. The
// optional delegates default to the OpenTelemetry specification values:
// always-on for sampled parents and always-off for unsampled parents, for
// both remote and local parents.

///|
pub fn Sampler::parent_based(
  root : Sampler,
  remote_parent_sampled? : Sampler,
  remote_parent_not_sampled? : Sampler,
  local_parent_sampled? : Sampler,
  local_parent_not_sampled? : Sampler,
) -> Sampler {
  let remote_sampled = remote_parent_sampled.unwrap_or_else(fn() {
    Sampler::always_on()
  })
  let remote_not_sampled = remote_parent_not_sampled.unwrap_or_else(fn() {
    Sampler::always_off()
  })
  let local_sampled = local_parent_sampled.unwrap_or_else(fn() {
    Sampler::always_on()
  })
  let local_not_sampled = local_parent_not_sampled.unwrap_or_else(fn() {
    Sampler::always_off()
  })
  let description = "ParentBased{root:" +
    root.description() +
    ",remoteParentSampled:" +
    remote_sampled.description() +
    ",remoteParentNotSampled:" +
    remote_not_sampled.description() +
    ",localParentSampled:" +
    local_sampled.description() +
    ",localParentNotSampled:" +
    local_not_sampled.description() +
    "}"
  let shutdown_called = Ref(false)
  let on_shutdown = Ref(fn() {
    root.shutdown()
    remote_sampled.shutdown()
    remote_not_sampled.shutdown()
    local_sampled.shutdown()
    local_not_sampled.shutdown()
  })
  let shutdown_for : (SamplingParameters) -> Bool = fn(parameters) {
    if shutdown_called.val {
      true
    } else {
      match parameters.parent {
        Some(ctx) =>
          if has_live_valid_ids(ctx) {
            let sampled = (ctx.trace_flags() & 1) != 0
            let delegate = if ctx.is_remote() {
              if sampled {
                remote_sampled
              } else {
                remote_not_sampled
              }
            } else if sampled {
              local_sampled
            } else {
              local_not_sampled
            }
            (delegate.shutdown_for)({ ..parameters, parent: Some(ctx), })
          } else {
            (root.shutdown_for)({ ..parameters, parent: None, })
          }
        None => (root.shutdown_for)(parameters)
      }
    }
  }
  {
    description,
    sample_result: fn(parameters) {
      if shutdown_for(parameters) {
        sampling_result(sampling_decision_drop())
      } else {
        match parameters.parent {
          Some(ctx) =>
            if has_live_valid_ids(ctx) {
              let sampled = (ctx.trace_flags() & 1) != 0
              let delegate = if ctx.is_remote() {
                if sampled {
                  remote_sampled
                } else {
                  remote_not_sampled
                }
              } else if sampled {
                local_sampled
              } else {
                local_not_sampled
              }
              delegate.should_sample_result_parameters({
                ..parameters,
                parent: Some(ctx),
              })
            } else {
              root.should_sample_result_parameters({
                ..parameters,
                parent: None,
              })
            }
          None => root.should_sample_result_parameters(parameters)
        }
      }
    },
    on_shutdown,
    shutdown_called,
    shutdown_for,
    is_shutdown: fn() { shutdown_called.val },
  }
}

// Run the sampler with the full set of sampling parameters and return the
// annotations along with the decision. A shut-down sampler drops the request.

///|
pub fn Sampler::should_sample_result_parameters(
  self : Sampler,
  parameters : SamplingParameters,
) -> SamplingResult {
  if self.shutdown_called.val || (self.shutdown_for)(parameters) {
    sampling_result(sampling_decision_drop())
  } else {
    (self.sample_result)(parameters)
  }
}

// Run the sampler with the full set of sampling parameters. This is the
// decision-only view of `should_sample_result_parameters`.

///|
pub fn Sampler::should_sample_parameters(
  self : Sampler,
  parameters : SamplingParameters,
) -> SamplingDecision {
  self.should_sample_result_parameters(parameters).decision
}

// Run the sampler for the given parent context and trace ID. Span-specific
// parameters are empty: the name is "", the kind is `Internal`, and no
// attributes or links are supplied. Use `should_sample_parameters` to expose
// them to a custom sampler.

///|
pub fn Sampler::should_sample(
  self : Sampler,
  parent : @api.SpanContext?,
  trace_id : Array[Int32],
) -> SamplingDecision {
  self.should_sample_parameters({
    parent,
    trace_id,
    name: "",
    kind: @api.SpanKind::Internal,
    attributes: Map([]),
    links: [],
  })
}

// The ratio configured through `OTEL_TRACES_SAMPLER_ARG`, or 1.0 when the
// variable is absent, not a number, NaN, or outside the `[0..1]` range.

///|
fn sampler_ratio_from_env() -> Double {
  match @env.get_env_var("OTEL_TRACES_SAMPLER_ARG") {
    Some(value) =>
      match parse_decimal_double(value.trim()) {
        Some(ratio) =>
          if ratio.is_nan() || ratio < 0.0 || ratio > 1.0 {
            1.0
          } else {
            ratio
          }
        None => 1.0
      }
    None => 1.0
  }
}

// Build a sampler from the standard `OTEL_TRACES_SAMPLER` and
// `OTEL_TRACES_SAMPLER_ARG` environment variables:
//
// - `always_on`, `always_off`
// - `traceidratio`, `parentbased_traceidratio` (ratio argument)
// - `parentbased_always_on` (the default), `parentbased_always_off`
//
// The sampler name is an enum value and is matched case-insensitively.
// Unknown values fall back to the default `parentbased_always_on` sampler,
// as required by the OpenTelemetry specification.

///|
pub fn Sampler::from_env() -> Sampler {
  let name = match @env.get_env_var("OTEL_TRACES_SAMPLER") {
    Some(value) => value.trim().to_lower()
    None => ""
  }
  match name {
    "always_on" => Sampler::always_on()
    "always_off" => Sampler::always_off()
    "traceidratio" => Sampler::trace_id_ratio_based(sampler_ratio_from_env())
    "parentbased_traceidratio" =>
      Sampler::parent_based(
        Sampler::trace_id_ratio_based(sampler_ratio_from_env()),
      )
    "parentbased_always_off" => Sampler::parent_based(Sampler::always_off())
    "parentbased_always_on" => Sampler::parent_based(Sampler::always_on())
    _ => Sampler::parent_based(Sampler::always_on())
  }
}

///|
pub extend SamplingDecision with Eq::{not_equal, equal}

///|
pub extend SamplingDecision with @debug.Debug::{to_repr}
