// The resource detector and annotating sampler snippets in the README must
// compile and behave as documented for façade-only users.

///|
struct ReadmeHostDetector {
  host : String
}

///|
pub fn ReadmeHostDetector::new(host : String) -> ReadmeHostDetector {
  { host, }
}

///|
pub impl @sdk.ResourceDetector for ReadmeHostDetector with fn detect(self) {
  @sdk.Resource::new(
    attributes=Map([("host.name", @sdk.StringValue(self.host))]),
  )
}

///|
pub extend ReadmeHostDetector with @sdk.ResourceDetector::{detect}

///|
test "readme_resource_detector_snippet_works" {
  let provider = @moonotel.setup(
    service_name="checkout",
    resource_detectors=[ReadmeHostDetector::new("checkout-1")],
    exporters=["none"],
    install_global=false,
  )
  assert_eq(
    provider.resource().get("host.name"),
    Some(@sdk.StringValue("checkout-1")),
  )
  provider.shutdown()
}

///|
test "readme_annotating_sampler_snippet_works" {
  let sampler = @sdk.Sampler::new_result("Annotating", fn(parameters) {
    if parameters.name == "health-check" {
      @sdk.sampling_result(
        @sdk.sampling_decision_drop(),
        attributes=Map([("sampling.reason", @sdk.StringValue("dropped"))]),
      )
    } else {
      @sdk.sampling_result(
        @sdk.sampling_decision_record_and_sample(),
        attributes=Map([("sampling.reason", @sdk.StringValue("route"))]),
        tracestate="vendor=route",
      )
    }
  })
  let exporter = @sdk.InMemorySpanExporter::new()
  let provider = @sdk.TracerProviderSdk::new(service_name="checkout")
    .with_sampler(sampler)
    .with_span_processor(@sdk.SimpleSpanProcessor::new(exporter))
  let tracer = provider.get_tracer("checkout")
  let span = tracer.start_root_span("operation")
  span.end()
  let data = exporter.exported_spans()[0]
  assert_eq(
    data.attributes.get("sampling.reason"),
    Some(@sdk.StringValue("route")),
  )
  assert_eq(data.span_context.tracestate(), "vendor=route")
  provider.shutdown()
}
