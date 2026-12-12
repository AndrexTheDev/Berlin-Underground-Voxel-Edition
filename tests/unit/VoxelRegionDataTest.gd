class_name VoxelRegionDataTest
extends GdUnitTestSuite

const RegionFormat = preload("res://src/world/voxel/voxel_region_data.gd")


func test_decodes_region_header_and_voxel_order() -> void:
	var raw_voxels := PackedByteArray([0, 1, 2, 3])
	var decoded := RegionFormat.decode_bytes(_encode_region())

	assert_bool(bool(decoded.get("ok", false))).is_true()
	assert_int(int(decoded["region_x"])).is_equal(2)
	assert_int(int(decoded["region_z"])).is_equal(-1)
	assert_int(int(decoded["base_y"])).is_equal(-2)
	assert_int(RegionFormat.voxel_at(decoded, 0, 0, 0)).is_equal(0)
	assert_int(RegionFormat.voxel_at(decoded, 1, 0, 0)).is_equal(1)
	assert_int(RegionFormat.voxel_at(decoded, 0, 0, 1)).is_equal(2)
	assert_int(RegionFormat.voxel_at(decoded, 1, 0, 1)).is_equal(3)
	assert_int(RegionFormat.voxel_at(decoded, 2, 0, 0)).is_equal(-1)
	assert_int(RegionFormat.crc32(raw_voxels)).is_equal(0x8BB98613)


func test_rejects_bad_version_and_checksum() -> void:
	var invalid_version := _encode_region()
	invalid_version.encode_u16(4, 99)
	var version_result := RegionFormat.decode_bytes(invalid_version)
	assert_bool(bool(version_result.get("ok", true))).is_false()
	assert_str(str(version_result.get("error", ""))).contains("version")

	var invalid_checksum := _encode_region()
	invalid_checksum.encode_u32(32, (invalid_checksum.decode_u32(32) + 1) & 0xFFFFFFFF)
	var checksum_result := RegionFormat.decode_bytes(invalid_checksum)
	assert_bool(bool(checksum_result.get("ok", true))).is_false()
	assert_str(str(checksum_result.get("error", ""))).contains("checksum")


func test_rejects_runtime_only_workbench_material_in_source_buvx() -> void:
	var raw_voxels := PackedByteArray([8, 1, 2, 3])
	var encoded := _encode_region()
	encoded.resize(RegionFormat.HEADER_BYTES)
	encoded.encode_u32(32, RegionFormat.crc32(raw_voxels))
	encoded.append_array(raw_voxels.compress(FileAccess.COMPRESSION_DEFLATE))
	var result := RegionFormat.decode_bytes(encoded)
	assert_bool(bool(result.get("ok", true))).is_false()
	assert_str(str(result.get("error", ""))).contains("unknown material")


func test_rejects_truncated_header() -> void:
	var result := RegionFormat.decode_bytes(PackedByteArray([0x42, 0x55, 0x56, 0x58]))
	assert_bool(bool(result.get("ok", true))).is_false()
	assert_str(str(result.get("error", ""))).contains("truncated")


func _encode_region() -> PackedByteArray:
	var raw_voxels := PackedByteArray([0, 1, 2, 3])
	# Python zlib.compress(bytes([0, 1, 2, 3])) from the importer fixture.
	var compressed := PackedByteArray(
		[0x78, 0x9C, 0x63, 0x60, 0x64, 0x62, 0x06, 0x00, 0x00, 0x0E, 0x00, 0x07]
	)
	var encoded := PackedByteArray()
	encoded.resize(36)
	var magic := "BUVX".to_ascii_buffer()
	for index in range(magic.size()):
		encoded[index] = magic[index]
	encoded.encode_u16(4, 1)
	encoded.encode_u16(6, 1)
	encoded.encode_s32(8, 2)
	encoded.encode_s32(12, -1)
	encoded.encode_s32(16, -2)
	encoded.encode_u16(20, 100)
	encoded.encode_u16(22, 2)
	encoded.encode_u16(24, 2)
	encoded.encode_u16(26, 1)
	encoded.encode_u32(28, raw_voxels.size())
	encoded.encode_u32(32, RegionFormat.crc32(raw_voxels))
	encoded.append_array(compressed)
	return encoded
