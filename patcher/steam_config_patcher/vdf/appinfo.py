import struct

from steam_config_patcher.vdf import binary

MAGIC_V40 = 0x07564428
MAGIC_V41 = 0x07564429
MAGIC_V42 = 0x0756442A

_HEADER = struct.Struct("<II")
_STRING_TABLE_OFFSET = struct.Struct("<q")
_SHARD_HEADER = struct.Struct("<IIIIIIIII")
_SHARD_INDEX_ENTRY = struct.Struct("<IIII")
_UINT32 = struct.Struct("<I")

_APP_HEADER_AFTER_SIZE = 4 + 4 + 8 + 20 + 4 + 20
_BINARY_SHA1_SIZE = 20


class AppInfoError(ValueError):
    pass


def shard_index(app_id: int) -> int:
    """Return the v42 appinfo shard index (0..255) for a Steam app ID."""
    h = app_id & 0xFFFFFFFF
    h ^= h >> 16
    h = (h * 0x85EBCA6B) & 0xFFFFFFFF
    h ^= h >> 13
    h = (h * 0xC2B2AE35) & 0xFFFFFFFF
    h ^= h >> 16
    return h & 0xFF


def _read_string_table(
    data: bytes, offset: int, count: int | None = None, end_limit: int | None = None
) -> list[str]:
    if count is None:
        if offset + _UINT32.size > len(data):
            raise AppInfoError("truncated string table header")
        (count,) = _UINT32.unpack_from(data, offset)
        position = offset + _UINT32.size
    else:
        position = offset
    limit = len(data) if end_limit is None else end_limit
    strings: list[str] = []
    for _ in range(count):
        end = data.find(b"\x00", position, limit)
        if end == -1:
            raise AppInfoError("unterminated string in string table")
        strings.append(data[position:end].decode("utf-8"))
        position = end + 1
    return strings


def _string_table_key_reader(strings: list[str]) -> binary.KeyReader:
    def read_key(data: bytes, offset: int) -> tuple[str, int]:
        (index,) = _UINT32.unpack_from(data, offset)
        try:
            return strings[index], offset + _UINT32.size
        except IndexError:
            raise AppInfoError(f"string table index {index} out of range")

    return read_key


def _load_shard(
    data: bytes, offset: int, app_ids: set[int] | None = None
) -> dict[int, dict]:
    if offset + _SHARD_HEADER.size > len(data):
        raise AppInfoError("truncated appinfo shard header")
    (
        _shard_idx,
        _shard_count,
        app_count,
        index_size,
        string_count,
        string_table_size,
        data_section_size,
        _index_crc,
        _header_crc,
    ) = _SHARD_HEADER.unpack_from(data, offset)

    index_offset = offset + _SHARD_HEADER.size
    string_table_offset = index_offset + index_size
    data_start = string_table_offset + string_table_size
    data_limit = data_start + data_section_size
    if data_limit > len(data):
        raise AppInfoError("truncated appinfo shard")

    read_key = _string_table_key_reader(
        _read_string_table(
            data, string_table_offset, count=string_count, end_limit=data_start
        )
    )

    result: dict[int, dict] = {}
    pos = index_offset
    for _ in range(app_count):
        if pos + _SHARD_INDEX_ENTRY.size > string_table_offset:
            raise AppInfoError("truncated appinfo shard index")
        app_id, data_offset, entry_size, summary_size = _SHARD_INDEX_ENTRY.unpack_from(
            data, pos
        )
        next_pos = pos + _SHARD_INDEX_ENTRY.size + summary_size
        if next_pos > string_table_offset:
            raise AppInfoError("truncated appinfo shard index entry")

        if app_ids is None or app_id in app_ids:
            entry_start = data_start + data_offset
            entry_end = entry_start + entry_size
            if entry_size < _BINARY_SHA1_SIZE or entry_end > data_limit:
                raise AppInfoError(f"truncated appinfo shard entry for app {app_id}")
            block, _ = binary.read_block(
                data, entry_start + _BINARY_SHA1_SIZE, read_key=read_key
            )
            common = _find_common(block)
            if common is not None:
                result[app_id] = common

        pos = next_pos

    return result


def load_common(data: bytes, app_ids: set[int] | None = None) -> dict[int, dict]:
    if len(data) < _HEADER.size:
        raise AppInfoError("truncated appinfo.vdf header")
    (magic, _universe) = _HEADER.unpack_from(data, 0)
    if magic not in (MAGIC_V40, MAGIC_V41, MAGIC_V42):
        raise AppInfoError(f"unsupported appinfo.vdf version 0x{magic:08x}")

    if magic == MAGIC_V42:
        return _load_shard(data, _HEADER.size, app_ids=app_ids)

    offset = _HEADER.size
    read_key: binary.KeyReader = binary._read_cstring
    if magic == MAGIC_V41:
        (string_table_offset,) = _STRING_TABLE_OFFSET.unpack_from(data, offset)
        offset += _STRING_TABLE_OFFSET.size
        read_key = _string_table_key_reader(
            _read_string_table(data, string_table_offset)
        )

    result: dict[int, dict] = {}
    while offset < len(data):
        (app_id,) = _UINT32.unpack_from(data, offset)
        if app_id == 0:
            break
        (size,) = _UINT32.unpack_from(data, offset + _UINT32.size)
        next_offset = offset + 2 * _UINT32.size + size

        if app_ids is None or app_id in app_ids:
            blob_offset = offset + 2 * _UINT32.size + _APP_HEADER_AFTER_SIZE
            block, _ = binary.read_block(data, blob_offset, read_key=read_key)
            common = _find_common(block)
            if common is not None:
                result[app_id] = common

        offset = next_offset

    return result


def _find_common(block: dict) -> dict | None:
    for value in block.values():
        if isinstance(value, dict):
            common = value.get("common")
            if isinstance(common, dict):
                return common
    return None


def icon_hash(common: dict) -> str | None:
    for key in ("icon", "clienticon"):
        value = common.get(key)
        if isinstance(value, str) and value:
            return value
    return None
