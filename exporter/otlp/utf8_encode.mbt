// Encode a string view as UTF-8, replacing unpaired UTF-16 surrogates with
// U+FFFD so that invalid strings cannot abort the encoder.

///|
fn encode_utf8_lossy(value : StringView) -> Bytes {
  @text.encode_utf8_lossy(value)
}
