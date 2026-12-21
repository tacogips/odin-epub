package epub

import "core:compress"
import "core:compress/deflate"
import "core:hash"
import "core:io"
import "base:runtime"

@(private)
Zip_Sink :: struct {
	bytes: []u8,
	written: int,
}

// An expected output size of zero must reject even the first byte.
// Never grow the destination or accept a partial chunk on overflow.
@(private)
zip_write :: proc(data: rawptr, mode: io.Stream_Mode, bytes: []byte, offset: i64, whence: io.Seek_From) -> (i64, io.Error) {
	if mode == .Query {return io.query_utility({.Query, .Write})}
	if mode != .Write {return 0, .Unsupported}
	sink := (^Zip_Sink)(data)
	rest := sink.bytes[sink.written:]
	if len(bytes) > len(rest) {return 0, .Buffer_Full}
	sink.written += copy(rest, bytes)
	return i64(len(bytes)), nil
}

@(private)
zip_entry_fits :: proc(entry: Zip_Central, payload: []u8, limit: u64) -> bool {
	return !entry.directory && entry.compressed <= MAX_COMPRESSED_BYTES &&
	       entry.inflated <= MAX_ENTRY_BYTES && u64(entry.inflated) <= limit &&
	       len(payload) == int(entry.compressed)
}

// Directory and local headers have been validated. On success the caller
// owns the buffer. No partial data escapes a failed stream or CRC check.
@(private)
zip_deflated_payload :: proc(entry: Zip_Central, payload: []u8, limit: u64, allocator := context.allocator) -> ([dynamic]u8, bool) {
	data, err := zip_inflate(entry, payload, limit, allocator)
	return data, err == .None
}

@(private)
zip_inflate :: proc(entry: Zip_Central, payload: []u8, limit: u64, allocator: runtime.Allocator) -> ([dynamic]u8, Control_Error) {
	if entry.method != 8 || !zip_entry_fits(entry, payload, limit) {return nil, .Corrupt}
	size := int(entry.inflated)
	out: [dynamic]u8
	if size > 0 {
		buf, alloc_err := make([dynamic]u8, size, size, allocator)
		// dev-2026-12 can return an empty dynamic array with no error
		// for a refusing allocator. Never pass that buffer to the codec.
		if alloc_err != .None || len(buf) != size || raw_data(buf) == nil {
			delete(buf)
			return nil, .Out_Of_Memory
		}
		out = buf
	}
	sink := Zip_Sink{bytes = out[:]}
	input := payload
	ctx := compress.init_context_from_slice(&input)
	err := deflate.decompress_raw_to_writer({procedure = zip_write, data = &sink}, &ctx, size,
	                                       {max_output_size = size}, allocator)
	if err != nil || len(ctx.window) != 0 || sink.written != size || hash.crc32(out[:]) != entry.crc {
		delete(out)
		if _, failed := err.(runtime.Allocator_Error); failed {return nil, .Out_Of_Memory}
		return nil, .Corrupt
	}
	return out, .None
}
