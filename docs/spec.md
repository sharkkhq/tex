# `TEX1` Binary Container Specification (v1)

## 1. Overview

`TEX1` (`.tex`) is a little-endian, Page-0 isolated, tail-first streamable GPU texture container designed for deterministic offline baking and zero-copy progressive runtime streaming.

Key properties:

- **Little-endian, naturally aligned `layout=c` structs** with zero implicit padding.
- **Page-0 isolation**: `TexHeader` (`128 B`) occupies `[0x00 .. 0x80)` of Page 0. The mip descriptor table begins at `mip_table_off >= (1 << page_shift)` (`page_shift ∈ [12..16]`, default `14` = `16384 B`).
- **Strict tail-first mip ordering**: `table[0]` describes the coarsest mip (`mip_count - 1`) and `table[mip_count - 1]` describes the finest mip (`0`). Payloads follow the same ascending non-overlapping order, each aligned to `64 B` for direct GPU DMA upload.
- **Explicit color-space contract**: Every container declares `TEX_CS_LINEAR` or `TEX_CS_SRGB`; illegal pairings are rejected unconditionally.
- **Fail-closed validation**: Unknown flag bits, non-zero reserved bytes, non-finite floats, non-tail-first ordering, unaligned offsets, and any CRC32C or BLAKE3-256 mismatch are rejected.

---

## 2. File Layout

```text
Offset 0x0000                       +-------------------------------+
                                    | TexHeader (128 B)             |
Offset 0x0080 .. mip_table_off      | Zero-padded Page 0            |
Offset mip_table_off (>= 1<<shift)  +-------------------------------+
                                    | TexMipDesc[0] (coarsest) 32 B |
                                    | ...                           |
                                    | TexMipDesc[N-1] (finest) 32 B |
                                    | Zero padding to 64 B boundary |
Offset payload_off (64 B aligned)   +-------------------------------+
                                    | Mip (N-1) payload (64 B align)|
                                    | Zero padding to 64 B boundary |
                                    | ...                           |
                                    | Mip 0 payload     (64 B align)|
Offset file_bytes                   +-------------------------------+

Integrity coverage:
  header_crc32c  = CRC32C([0x00 .. 0x78) || [0x7C .. 0x80))
  payload_blake3 = BLAKE3-256([mip_table_off .. file_bytes))
  mip_crc32c[i]  = CRC32C([data_off .. data_off + stored_bytes))
```

---

## 3. Constants & Enumerations

### 3.1 Magic & Version

| Name | Type | Value | Description |
| :--- | :--- | :--- | :--- |
| `TEX1_MAGIC` | `u32` | `0x31584554` | `"TEX1"` little-endian |
| `TEX1_VERSION` | `u16` | `1` | Container format version |

### 3.2 Pixel Formats & Color-Space Legality Matrix

| Constant | Value | Footprint | `TEX_CS_LINEAR` (0) | `TEX_CS_SRGB` (1) |
| :--- | ---: | :--- | :---: | :---: |
| `TEX_FMT_BC1` | `1` | 8 B / 4×4 block | Allowed | Allowed |
| `TEX_FMT_BC2` | `2` | 16 B / 4×4 block | Allowed | Allowed |
| `TEX_FMT_BC3` | `3` | 16 B / 4×4 block | Allowed | Allowed |
| `TEX_FMT_BC4` | `4` | 8 B / 4×4 block | Allowed | **Forbidden (`ERR_INVAL`)** |
| `TEX_FMT_BC5` | `5` | 16 B / 4×4 block | Allowed | **Forbidden (`ERR_INVAL`)** |
| `TEX_FMT_BC6H_UF16` | `6` | 16 B / 4×4 block | Allowed | **Forbidden (`ERR_INVAL`)** |
| `TEX_FMT_BC7` | `7` | 16 B / 4×4 block | Allowed | Allowed |
| `TEX_FMT_ASTC_4X4` | `8` | 16 B / 4×4 block | Allowed | Allowed |
| `TEX_FMT_RGBA8` | `9` | 4 B / texel | Allowed | Allowed |
| `TEX_FMT_RGBA16F` | `10` | 8 B / texel | Allowed | **Forbidden (`ERR_INVAL`)** |
| `TEX_FMT_RGBA8_SNORM` | `11` | 4 B / texel | Allowed | **Forbidden (`ERR_INVAL`)** |

### 3.3 Dimensions (`1..4`)

| Constant | Value | `depth_or_layers` Rule | Mip Depth Behavior |
| :--- | ---: | :--- | :--- |
| `TEX_DIM_2D` | `1` | Must equal `1` | Constant `1` |
| `TEX_DIM_2D_ARRAY` | `2` | `>= 1` | Constant `depth_or_layers` |
| `TEX_DIM_CUBEMAP` | `3` | `> 0` and `(depth_or_layers % 6) == 0` | Constant `depth_or_layers` |
| `TEX_DIM_3D` | `4` | `>= 1` | Halved per mip: `max(1, depth_or_layers >> m)` |

### 3.4 Wrap Modes (`0..3`)

- `0` = `TEX_WRAP_REPEAT`
- `1` = `TEX_WRAP_MIRROR`
- `2` = `TEX_WRAP_CLAMP_EDGE`
- `3` = `TEX_WRAP_CLAMP_BORDER`

### 3.5 Compression Modes (`0..2`)

- `0` = `TEX_COMP_NONE` (raw uncompressed GPU upload bytes; `stored_bytes == uncompressed_bytes`)
- `1` = `TEX_COMP_LZ4` (standard LZ4 block)
- `2` = `TEX_COMP_ZSTD` (RFC 8878 Zstandard frame)

### 3.6 Header Flags (`TEX_F_KNOWN_MASK = 0x0000_001F`)

| Bit | Constant | Meaning |
| :--- | :--- | :--- |
| `1 << 0` | `TEX_F_PREMULTIPLIED_ALPHA` | RGB channels are premultiplied by alpha |
| `1 << 1` | `TEX_F_NORMAL_DERIVE_Z` | Two-channel tangent-space XY normal; reconstruct `Z = sqrt(max(0, 1 - x^2 - y^2))` |
| `1 << 2` | `TEX_F_ANIMATED_LOOP` | `2D_ARRAY` frames loop at `frame_rate_hz` |
| `1 << 3` | `TEX_F_LUT_1D_ROW` | 1D row lookup table |
| `1 << 4` | `TEX_F_TAIL_STREAMABLE` | Mips stored coarsest-to-finest for partial streaming |

Any bit outside `0x0000_001F` MUST be rejected with `ERR_INVAL`.

---

## 4. Struct Definitions

### 4.1 `TexHeader` (`128 B`)

| Offset | Size | Field | Type | Constraints |
| :--- | ---: | :--- | :--- | :--- |
| `0x00` | 4 | `magic` | `u32` | `0x31584554` (`"TEX1"`) |
| `0x04` | 2 | `format_version` | `u16` | `1` |
| `0x06` | 2 | `pixel_format` | `u16` | `1..11` |
| `0x08` | 4 | `flags` | `u32` | `(flags & ~0x1F) == 0` |
| `0x0C` | 4 | `width` | `u32` | `> 0` |
| `0x10` | 4 | `height` | `u32` | `> 0` |
| `0x14` | 4 | `depth_or_layers` | `u32` | See §3.3 |
| `0x18` | 1 | `dimension` | `u8` | `1..4` |
| `0x19` | 1 | `color_space` | `u8` | `0..1`, legal for `pixel_format` |
| `0x1A` | 1 | `mip_count` | `u8` | `1..16` |
| `0x1B` | 1 | `tail_mip_count` | `u8` | `1..mip_count` |
| `0x1C` | 1 | `wrap_u` | `u8` | `0..3` |
| `0x1D` | 1 | `wrap_v` | `u8` | `0..3` |
| `0x1E` | 1 | `wrap_w` | `u8` | `0..3` |
| `0x1F` | 1 | `max_aniso` | `u8` | `1..16` |
| `0x20` | 8 | `mip_table_off` | `u64` | `>= (1 << page_shift)`, 8-byte aligned |
| `0x28` | 8 | `payload_off` | `u64` | `>= mip_table_off + mip_count * 32`, 64-byte aligned |
| `0x30` | 8 | `payload_bytes` | `u64` | `== file_bytes - payload_off` |
| `0x38` | 8 | `file_bytes` | `u64` | Exact total container byte length |
| `0x40` | 16 | `avg_color_linear` | `[4]f32` | All 4 lanes finite (no `NaN`/`Inf`) |
| `0x50` | 4 | `frame_rate_hz` | `f32` | Finite and `>= 0.0` |
| `0x54` | 4 | `source_kind` | `u32` | Optional provenance tag (`0` = native) |
| `0x58` | 32 | `payload_blake3` | `[32]u8` | BLAKE3-256 over `[mip_table_off .. file_bytes)` |
| `0x78` | 4 | `header_crc32c` | `u32` | CRC32C over `[0x00..0x78) \|\| [0x7C..0x80)` |
| `0x7C` | 1 | `page_shift` | `u8` | `12..16` (default `14` = `16384 B`) |
| `0x7D` | 3 | `reserved0` | `[3]u8` | Must be `[0, 0, 0]` |

### 4.2 `TexMipDesc` (`32 B`)

| Offset | Size | Field | Type | Constraints |
| :--- | ---: | :--- | :--- | :--- |
| `0x00` | 8 | `data_off` | `u64` | `>= payload_off`, 64-byte aligned, non-overlapping ascending |
| `0x08` | 4 | `stored_bytes` | `u32` | `> 0`; `== uncompressed_bytes` if `compression == 0` |
| `0x0C` | 4 | `uncompressed_bytes` | `u32` | Must match exact `mip_layout` total bytes (§5) |
| `0x10` | 1 | `mip_level` | `u8` | Must equal `(mip_count - 1) - i` |
| `0x11` | 1 | `compression` | `u8` | `0..2` |
| `0x12` | 2 | `flags` | `u16` | Must be `0` |
| `0x14` | 4 | `row_pitch_bytes` | `u32` | Must match exact `mip_layout` row pitch (§5) |
| `0x18` | 4 | `slice_pitch_bytes` | `u32` | Must match exact `mip_layout` slice pitch (§5) |
| `0x1C` | 4 | `mip_crc32c` | `u32` | CRC32C over `[data_off .. data_off + stored_bytes)` |

---

## 5. Exact Per-Mip Byte-Size Formula

For logical mip level `m ∈ [0 .. mip_count - 1]` (all intermediate arithmetic performed in 64-bit unsigned integers, failing with `ERR_INVAL` if any result exceeds `u32::MAX`):

```text
mw = max(1, width  >> m)
mh = max(1, height >> m)
md = (dimension == TEX_DIM_3D) ? max(1, depth_or_layers >> m) : depth_or_layers

if pixel_format in {BC1, BC2, BC3, BC4, BC5, BC6H_UF16, BC7, ASTC_4X4}:
    bpb       = (pixel_format in {BC1, BC4}) ? 8 : 16
    blocks_x  = (mw + 3) >> 2
    blocks_y  = (mh + 3) >> 2
    row_pitch = blocks_x * bpb
    slice_sz  = row_pitch * blocks_y
else:  // RGBA8 (4 B), RGBA16F (8 B), RGBA8_SNORM (4 B)
    bpp       = (pixel_format == TEX_FMT_RGBA16F) ? 8 : 4
    row_pitch = mw * bpp
    slice_sz  = row_pitch * mh

total_bytes = slice_sz * md
```

---

## 6. Security & Validation Invariants

1. **Snapshot-before-validate**: Readers copy `TexHeader` and each `TexMipDesc` into private local storage before validating any field, preventing TOCTOU races on shared/memory-mapped buffers and supporting arbitrary unaligned buffer addresses.
2. **Strict tail-first order & non-overlap**: Entry `i` must satisfy `mip_level == (mip_count - 1) - i` and `data_off >= prev_end` (starting from `prev_end = payload_off`), guaranteeing O(N) non-overlapping span verification.
3. **Deterministic encoding**: All padding bytes in Page 0, between the mip table and `payload_off`, and between 64-byte-aligned mip payloads are zero-filled so identical inputs always produce bit-identical `.tex` files across all hosts.

---

## 7. Semantic Mip Generation (`tex/tex_mip.asm`)

Freestanding RGBA8 2× polyphase mip downsampler (`downsample_mip`) supporting odd/NPOT dimensions without dropping edge texels (exact area-weighted 3-tap box filter when `src_w` or `src_h` is odd):

| Mode Constant | Value | Semantics |
| :--- | ---: | :--- |
| `TEX_MIP_SRGB_ALBEDO` | `0` | Exact IEC 61966-2-1 sRGB→linear EOTF, premultiplied-alpha linear box filter (falls back to unweighted linear RGB when all alphas are zero), linear→sRGB OETF. |
| `TEX_MIP_LINEAR` | `1` | Direct linear-space box filter for roughness, metallic, AO, and height maps. |
| `TEX_MIP_NORMAL` | `2` | Unpack `[0..255]` → `[-1..+1]` (reconstructing `z = sqrt(max(0, 1 - x^2 - y^2))` when `B == 0`), sum 3D vectors, renormalize to unit length (fallback `(0, 0, 1)` when `len < 1e-6`), repack to `[0..255]`. |
| `TEX_MIP_ALPHA_COVERAGE` | `3` | Premultiplied linear sRGB RGB + linear alpha filtering, paired with `measure_alpha_coverage` and `preserve_alpha_coverage` (12-step binary search on alpha scale `[0.25 .. 4.0]`) to preserve mip-0 alpha-test coverage. |

---

## 8. Native GPU Block Codecs (`tex/tex_codec.asm`)

Freestanding Khronos-compliant `(rgba, w, h, dst, dst_cap) -> (usize, i64)` encoders and reference decoders supporting arbitrary NPOT dimensions via edge-texel clamping in partial 4×4 blocks:

| Format | Footprint | Encoder | Reference Decoder |
| :--- | :--- | :--- | :--- |
| `TEX_FMT_BC1` | 8 B / 4×4 | Principal-axis RGB565 endpoints + 1-step least-squares refinement; 4-color opaque (`c0 > c1`) and 3-color + 1-bit punch-through alpha (`c0 <= c1`). | Exact Khronos `decode_bc1`. |
| `TEX_FMT_BC3` | 16 B / 4×4 | Dual-mode BC4 alpha block + opaque BC1 RGB block. | Exact Khronos `decode_bc3`. |
| `TEX_FMT_BC4` | 8 B / 4×4 | Single-channel R evaluating both 8-level (`a0 > a1`) and 6-level+0/255 (`a0 <= a1`) modes. | Exact `decode_bc4` outputting `(r, r, r, 255)`. |
| `TEX_FMT_BC5` | 16 B / 4×4 | Independent BC4 blocks for normal X (`R`) and Y (`G`). | Exact `decode_bc5` reconstructing unit `Z = sqrt(max(0, 1 - nx^2 - ny^2))` into `B`, `A = 255`. |
| `TEX_FMT_BC7` | 16 B / 4×4 | Khronos BPTC Mode 6 (1-subset 7.7.7.7 RGBA + 2 unique p-bits, 4-bit indices, least-squares refinement) and Mode 1 (2-subset 6.6.6 RGB + 2 shared p-bits, 3-bit indices across partitions `0..15` for opaque blocks), picking strictly lower SSE. | Native-profile Khronos `decode_bc7` supporting Mode 6 and Mode 1 (partitions `0..15`); returns `ERR_INVAL` on reserved `0x00` mode byte or unsupported modes/partitions. |
| `TEX_FMT_ASTC_4X4` | 16 B / 4×4 | Khronos ASTC 4×4 LDR: Void-Extent LDR (`lo = 0xFFFFFFFFFFFFFDFC`, 4× UNORM16 RGBA) for constant blocks; 1-partition CEM 8 (Range 255) + 4×4 3-bit weights (`block_mode = 0x053`) for opaque blocks; 1-partition CEM 12 (Range 255) + 4×4 2-bit weights (`block_mode = 0x042`) for transparent blocks. | Native-profile Khronos `decode_astc_4x4` supporting Void-Extent LDR (validating reserved bits `[11:10] == 0b11` and 2D void-extent coordinate legality per Khronos §23.24), CEM 8, and CEM 12 with bit-reversed weight extraction, blue-contraction handling, and UNORM8 LDR channel decode (`c16 >> 8` for Void-Extent, `(c0*(64-w)+c1*w+32)>>6` interpolation). |

Unified dispatchers: `encode_blocks(fmt, rgba, w, h, dst, dst_cap)` and `decode_blocks(req: *const TexBlockDecodeReq)`.
