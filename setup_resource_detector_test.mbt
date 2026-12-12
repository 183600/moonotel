// `setup` accepts resource detectors and merges their attributes last, so a
// detector can refine both the environment resource and explicit resource
// options.

///|
pub struct SetupResourceDetector {
  attributes : Map[String, @sdk.AttributeValue]
}

///|
pub fn SetupResourceDetector::new(
  attributes : Map[String, @sdk.AttributeValue],
) -> SetupResourceDetector {
  { attributes, }
}

///|
pub impl @sdk.ResourceDetector for SetupResourceDetector with fn detect(self) {
  @sdk.Resource::new(attributes=self.attributes)
}

///|
pub extend SetupResourceDetector with @sdk.ResourceDetector::{detect}

///|
test "setup_merges_resource_detectors_after_explicit_resource_options" {
  let detector = SetupResourceDetector::new(
    Map([
      (@sdk.SERVICE_NAME, @sdk.StringValue("detected-service")),
      ("host.name", @sdk.StringValue("detected-host")),
    ]),
  )
  let resource = @sdk.Resource::new(
    attributes=Map([
      (@sdk.SERVICE_NAME, @sdk.StringValue("explicit-service")),
      ("deployment.environment", @sdk.StringValue("staging")),
    ]),
  )
  let provider = @moonotel.setup(
    resource~,
    resource_attributes=Map([
      ("deployment.environment", @sdk.StringValue("production")),
    ]),
    resource_detectors=[detector],
    exporters=["none"],
    install_global=false,
  )
  let attributes = provider.resource()
  // Detectors are merged last and override same-named resource values.
  assert_eq(
    attributes.get(@sdk.SERVICE_NAME),
    Some(@sdk.StringValue("detected-service")),
  )
  assert_eq(
    attributes.get("host.name"),
    Some(@sdk.StringValue("detected-host")),
  )
  // Attributes only carried by the explicit options are kept.
  assert_eq(
    attributes.get("deployment.environment"),
    Some(@sdk.StringValue("production")),
  )
  provider.shutdown()
}
