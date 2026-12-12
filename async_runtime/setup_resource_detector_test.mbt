// The async setup forwards resource detectors to the provider and merges
// their attributes after the explicit resource options.

///|
pub struct AsyncSetupResourceDetector {
  attributes : Map[String, @sdk.AttributeValue]
}

///|
pub fn AsyncSetupResourceDetector::new(
  attributes : Map[String, @sdk.AttributeValue],
) -> AsyncSetupResourceDetector {
  { attributes, }
}

///|
pub impl @sdk.ResourceDetector for AsyncSetupResourceDetector with fn detect(
  self,
) {
  @sdk.Resource::new(attributes=self.attributes)
}

///|
pub extend AsyncSetupResourceDetector with @sdk.ResourceDetector::{detect}

///|
async test "async_setup_merges_resource_detectors_last" {
  @async.with_task_group() <| group => {
    let detector = AsyncSetupResourceDetector::new(
      Map([
        (@sdk.SERVICE_NAME, @sdk.StringValue("async-detected")),
        ("host.name", @sdk.StringValue("async-host")),
      ]),
    )
    let resource = @sdk.Resource::new(
      attributes=Map([
        (@sdk.SERVICE_NAME, @sdk.StringValue("async-explicit")),
        ("deployment.environment", @sdk.StringValue("staging")),
      ]),
    )
    let provider = @async_runtime.setup(
      group,
      resource~,
      resource_attributes=Map([
        ("deployment.environment", @sdk.StringValue("production")),
      ]),
      resource_detectors=[detector],
      exporters=["none"],
      install_global=false,
    )
    let attributes = provider.resource()
    assert_eq(
      attributes.get(@sdk.SERVICE_NAME),
      Some(@sdk.StringValue("async-detected")),
    )
    assert_eq(attributes.get("host.name"), Some(@sdk.StringValue("async-host")))
    assert_eq(
      attributes.get("deployment.environment"),
      Some(@sdk.StringValue("production")),
    )
  }
}
