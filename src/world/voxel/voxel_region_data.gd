class_name VoxelRegionData
extends RefCounted

## Reader for the versioned BUVX region files written by tools/geodata/import_regions.py.
## Payload order is Y-major, then Z, then X (X varies fastest).
const HEADER_BYTES := 36
const FORMAT_VERSION := 1
const FLAG_ZLIB := 1
const MAX_UNCOMPRESSED_BYTES := 64 * 1024 * 1024
# Material 8 is reserved for player-placed workbenches; imported BUVX palettes use 0–7.
const MAX_IMPORTED_MATERIAL_ID := 7
const MAX_MATERIAL_ID := 8


static func load_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return _failure("region file does not exist: %s" % path)
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _failure("could not open region file: %s" % path)
	var file_size := file.get_length()
	if file_size < HEADER_BYTES or file_size > MAX_UNCOMPRESSED_BYTES + HEADER_BYTES + 1024 * 1024:
		return _failure("region file size is outside the safe range")
	return decode_bytes(file.get_buffer(file_size))


static func decode_bytes(data: PackedByteArray) -> Dictionary:
	if data.size() < HEADER_BYTES:
		return _failure("truncated BUVX header")
	if data.size() > MAX_UNCOMPRESSED_BYTES + HEADER_BYTES + 1024 * 1024:
		return _failure("region file size is outside the safe range")
	if data.slice(0, 4).get_string_from_ascii() != "BUVX":
		return _failure("invalid BUVX magic")

	var version := data.decode_u16(4)
	var flags := data.decode_u16(6)
	var region_x := data.decode_s32(8)
	var region_z := data.decode_s32(12)
	var base_y := data.decode_s32(16)
	var voxel_size_cm := data.decode_u16(20)
	var width := data.decode_u16(22)
	var depth := data.decode_u16(24)
	var height := data.decode_u16(26)
	var uncompressed_size := data.decode_u32(28)
	var expected_crc := data.decode_u32(32)

	if version != FORMAT_VERSION:
		return _failure("unsupported BUVX version %d" % version)
	if flags != FLAG_ZLIB:
		return _failure("unsupported BUVX flags %d" % flags)
	if voxel_size_cm == 0 or width == 0 or depth == 0 or height == 0:
		return _failure("invalid zero-sized BUVX dimensions")
	var expected_size := width * depth * height
	if uncompressed_size != expected_size or uncompressed_size > MAX_UNCOMPRESSED_BYTES:
		return _failure("invalid or unsafe BUVX uncompressed size")

	var compressed := data.slice(HEADER_BYTES)
	var voxels := compressed.decompress(uncompressed_size, FileAccess.COMPRESSION_DEFLATE)
	if voxels.size() != uncompressed_size:
		return _failure("could not decompress the BUVX payload")
	if crc32(voxels) != expected_crc:
		return _failure("BUVX payload checksum mismatch")
	for material_id in voxels:
		if int(material_id) > MAX_IMPORTED_MATERIAL_ID:
			return _failure("BUVX payload contains an unknown material id")

	return {
		"ok": true,
		"region_x": region_x,
		"region_z": region_z,
		"base_y": base_y,
		"voxel_size_cm": voxel_size_cm,
		"width": width,
		"depth": depth,
		"height": height,
		"crc32": expected_crc,
		"voxels": voxels,
	}


static func voxel_at(decoded: Dictionary, x: int, y: int, z: int) -> int:
	if not bool(decoded.get("ok", false)):
		return -1
	var width := int(decoded["width"])
	var depth := int(decoded["depth"])
	var height := int(decoded["height"])
	if x < 0 or x >= width or y < 0 or y >= height or z < 0 or z >= depth:
		return -1
	var voxels: PackedByteArray = decoded["voxels"]
	var index := (y * depth + z) * width + x
	return int(voxels[index])


static func crc32(bytes: PackedByteArray) -> int:
	var checksum := 0xFFFFFFFF
	for byte_value in bytes:
		checksum = checksum ^ int(byte_value)
		for _bit in range(8):
			if (checksum & 1) != 0:
				checksum = (checksum >> 1) ^ 0xEDB88320
			else:
				checksum = checksum >> 1
	return (checksum ^ 0xFFFFFFFF) & 0xFFFFFFFF


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}
