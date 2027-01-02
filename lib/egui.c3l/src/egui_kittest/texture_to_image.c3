<*
 The row layout of a texture read back from the GPU (Rust: `egui_kittest/src/texture_to_image.rs`, `BufferDimensions`).
 The readback itself is in wgpu.c3 (feature EGUI_WGPU).
*>
module egui_kittest @feat(EGUI_KITTEST & !WASM);

<* Bytes per row of a texture copy must be a multiple of this (Rust: `wgpu::COPY_BYTES_PER_ROW_ALIGNMENT`). *>
const sz COPY_BYTES_PER_ROW_ALIGNMENT = 256;

<* The size of a 4 bytes per pixel image in a readback buffer, whose rows are padded (Rust: `BufferDimensions`). *>
struct BufferDimensions
{
	sz height;
	sz unpadded_bytes_per_row;
	sz padded_bytes_per_row;
}

<* The padded size of the rows of a `width` x `height` image. Rust: `BufferDimensions::new`. *>
fn BufferDimensions buffer_dimensions(sz width, sz height)
{
	sz unpadded_bytes_per_row = width * 4;
	sz padding = (COPY_BYTES_PER_ROW_ALIGNMENT - unpadded_bytes_per_row % COPY_BYTES_PER_ROW_ALIGNMENT) % COPY_BYTES_PER_ROW_ALIGNMENT;
	return { height, unpadded_bytes_per_row, unpadded_bytes_per_row + padding };
}

<*
 The pixels without the row padding, allocated with `allocator`. Rust: `BufferDimensions::unpad`.
 @require data.len >= self.padded_bytes_per_row * self.height
*>
fn char[] BufferDimensions.unpad(&self, Allocator allocator, char[] data)
{
	char[] pixels = alloc::alloc_array(allocator, char, self.unpadded_bytes_per_row * self.height);
	for (sz row = 0; row < self.height; row++)
	{
		pixels[row * self.unpadded_bytes_per_row : self.unpadded_bytes_per_row] = data[row * self.padded_bytes_per_row : self.unpadded_bytes_per_row];
	}
	return pixels;
}
