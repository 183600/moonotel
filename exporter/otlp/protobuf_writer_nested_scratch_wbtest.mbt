///|
test "proto writer root pool trims nested scratch buffers" {
  clear_encoder_pool()
  let root = ProtoWriter::with_capacity(1)
  root.buf = FixedArray::make(POOLED_BUFFER_BYTES + 1, b'\x00')
  let resource = root.take_scratch_with_capacity(POOLED_BUFFER_BYTES + 1)
  let scope = resource.take_scratch_with_capacity(POOLED_BUFFER_BYTES + 1)
  let attribute = scope.take_scratch_with_capacity(POOLED_BUFFER_BYTES + 1)
  attribute.write_varint(1UL)
  scope.release_scratch(attribute)
  resource.release_scratch(scope)
  root.release_scratch(resource)
  release_root_writer(root)
  assert_eq(encoder_pool.length(), 1)
  let pooled = encoder_pool[0]
  assert_eq(pooled.len, 0)
  assert_eq(pooled.buf.length(), POOLED_BUFFER_BYTES)
  assert_eq(pooled.scratch.length(), 1)
  assert_eq(pooled.scratch[0].len, 0)
  assert_eq(pooled.scratch[0].buf.length(), POOLED_BUFFER_BYTES)
  assert_eq(pooled.scratch[0].scratch.length(), 1)
  assert_eq(pooled.scratch[0].scratch[0].len, 0)
  assert_eq(pooled.scratch[0].scratch[0].buf.length(), POOLED_BUFFER_BYTES)
  assert_eq(pooled.scratch[0].scratch[0].scratch.length(), 1)
  assert_eq(pooled.scratch[0].scratch[0].scratch[0].len, 0)
  assert_eq(
    pooled.scratch[0].scratch[0].scratch[0].buf.length(),
    POOLED_BUFFER_BYTES,
  )
  clear_encoder_pool()
}
