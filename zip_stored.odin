package epub

import "core:hash"

// Validate a stored member before exposing its borrowed bytes. The caller must
// have validated the directory and local record and chosen the role-specific
// inflated-size limit. Failure never returns unverified bytes.
@(private)
zip_stored_payload :: proc(entry: Zip_Central, payload: []u8, limit: u64) -> ([]u8, bool) {
	if entry.method != 0 || !zip_entry_fits(entry, payload, limit) ||
	   entry.compressed != entry.inflated || hash.crc32(payload) != entry.crc {
		return nil, false
	}
	return payload, true
}
