# tex (`TEX1`)

**Tail-First Streamable GPU Texture Container** — freestanding dual-arch (`x86-64` & `AArch64`) encoder, validator, and mip decoder written in [Hydro](https://github.com/sharkkhq/sapphire) and compiled to portable [Sapphire](https://github.com/sharkkhq/sapphire) assembly.

## Highlights

- **Page-0 Header Isolation**: A fixed `128 B` `TexHeader` sits at byte `0` of Page 0 (`page_shift` default `14` = `16 KiB` for cross-host alignment across 4 KiB and 16 KiB page platforms; range `12..16`).
- **Tail-First Mip Storage**: Mip descriptors (`TexMipDesc`, `32 B`) and payloads are stored strictly **coarsest-to-finest** (`table[0]` = mip `mip_count - 1`, `table[mip_count - 1]` = mip `0`), enabling engines to map and render a valid mip-tail from a single initial read before progressively streaming higher-resolution mips.
- **64-Byte GPU DMA Alignment**: `payload_off` and every mip's `data_off` are strictly 64-byte aligned.
- **Explicit Color-Space Legality**: Every texture carries an explicit `TEX_CS_LINEAR` or `TEX_CS_SRGB` tag; illegal combinations (such as `SRGB` with `BC4`, `BC5`, `BC6H_UF16`, `RGBA16F`, or `RGBA8_SNORM`) are rejected with `ERR_INVAL`.
- **End-to-End Integrity**: Castagnoli `CRC32C` on the header and every mip payload, plus `BLAKE3-256` over `[mip_table_off .. file_bytes)`.
- **Per-Mip Compression**: `TEX_COMP_NONE`, `TEX_COMP_LZ4` (standard LZ4 block), and `TEX_COMP_ZSTD` (RFC 8878 Zstandard frame) selectable per mip level.
- **Zero-Heap, Zero-OS, Snapshot-Before-Validate**: Caller-owned scratch buffers, safe on unaligned input buffers, and immune to TOCTOU header mutation.

## Repository Layout

```text
sapphire.toml         Sapphire package manifest (`tex = "tex"`)
Makefile              Build, contract-check, dual-arch test, and EXE1 smoke targets
src/tex.hydro         Authoritative Hydro source (TEX1 container)
src/tex_mip.hydro     Semantic mip generation (sRGB, linear, normal, alpha coverage)
src/tex_codec.hydro   Native GPU block codecs (BC1, BC3, BC4, BC5, BC7, ASTC_4X4)
tex/tex.asm           Compiled portable dual-arch Sapphire assembly (0 B emitted on import)
tex/tex_mip.asm       Compiled portable dual-arch semantic mip module (0 B emitted on import)
tex/tex_codec.asm     Compiled portable dual-arch GPU block codec module (0 B emitted on import)
docs/spec.md          Normative TEX1 binary format specification
tests/test_core.hydro Round-trip & negative adversarial test suite
tests/host_test.asm   Dual-arch + macOS (`sysv_x64`, `aapcs64`, `darwin_a64`) test runner
tests/exe_smoke.asm   Freestanding `EXE1` smoke binary
```

## Quick Start

```sh
# Run contract verification (sysv_x64, aapcs64, darwin_a64), native x64 + qemu-aarch64 tests, and EXE1 builds
make all

# Recompile Hydro sources reproducibly
make hydro

# Static contract verification only
make check

# Run native x86-64 and QEMU AArch64 test suites
make test

# Build dual-arch EXE1 smoke binaries
make exe
```

## Public API (`tex/tex.asm`)

| Function | Purpose |
| :--- | :--- |
| `mip_layout(q, out)` | Overflow-safe exact `(width, height, depth_or_layers, row_pitch_bytes, slice_pitch_bytes, total_bytes)` for any supported format and dimension. |
| `mip_layout_hdr(hdr, mip_level, out)` | Convenience wrapper computing `mip_layout` from a `TexHeader`. |
| `open_header(buf, len, out_hdr)` | Snapshot-before-validate Page-0 header parser (requires only `len >= 128`). |
| `get_mip_desc(buf, len, hdr, mip_level, out_desc)` | Look up and validate the `TexMipDesc` for logical `mip_level` (`0` = finest). |
| `validate(buf, len, scratch_b3)` | Full container validation: header CRC32C, payload BLAKE3-256, strict tail-first order, non-overlapping 64 B aligned spans, exact mip layout, and per-mip CRC32C. |
| `decode_mip(buf, len, desc, dst, dst_cap, zstd_scratch)` | Verify `mip_crc32c` and copy/decompress (`NONE`/`LZ4`/`ZSTD`) a single mip into `dst`. |
| `encode(req)` | Deterministic `TEX1` encoder packing logical mips `[0..mip_count-1]` in strict tail-first order with zeroed padding, CRC32C, and BLAKE3-256. |

## Semantic Mip Generation (`tex/tex_mip.asm`)

| Function | Purpose |
| :--- | :--- |
| `downsample_mip(src_rgba, src_w, src_h, dst_rgba, mode, alpha_ref_u8)` | NPOT-safe polyphase 2× downsample supporting `TEX_MIP_SRGB_ALBEDO` (exact IEC 61966-2-1 EOTF/OETF + premultiplied alpha), `TEX_MIP_LINEAR`, `TEX_MIP_NORMAL` (unit-vector renormalization + `B==0` Z reconstruction), and `TEX_MIP_ALPHA_COVERAGE`. |
| `measure_alpha_coverage(rgba, w, h, alpha_ref_u8)` | Count pixels with `alpha >= alpha_ref_u8`. |
| `preserve_alpha_coverage(rgba, w, h, target_cov_num, target_cov_den, alpha_ref_u8)` | 12-step binary search on alpha scale `[0.25 .. 4.0]` to preserve mip-0 alpha-test coverage. |

## Native GPU Block Codecs (`tex/tex_codec.asm`)

| Function | Purpose |
| :--- | :--- |
| `encode_bc1` / `decode_bc1` | 8 B/4×4 opaque 4-color + 1-bit punch-through alpha BC1 codec. |
| `encode_bc3` / `decode_bc3` | 16 B/4×4 BC4 alpha + opaque BC1 RGB codec. |
| `encode_bc4` / `decode_bc4` | 8 B/4×4 single-channel R codec (8-level & 6-level+0/255 modes). |
| `encode_bc5` / `decode_bc5` | 16 B/4×4 dual-channel normal XY codec with unit Z reconstruction on decode. |
| `encode_bc7` / `decode_bc7` | 16 B/4×4 Khronos BPTC Mode 6 (RGBA) & Mode 1 (2-subset opaque RGB) codec. |
| `encode_astc_4x4` / `decode_astc_4x4` | 16 B/4×4 Khronos ASTC LDR codec (Void-Extent constant, CEM 8 3-bit weights, CEM 12 2-bit weights). |
| `encode_blocks` / `decode_blocks` | Unified format dispatchers across `BC1`, `BC3`, `BC4`, `BC5`, `BC7`, and `ASTC_4X4`. |

### Error Codes

| Constant | Value | Meaning |
| :--- | ---: | :--- |
| `OK` | `0` | Success |
| `ERR_INVAL` | `-1` | Invalid argument, unknown flag, illegal color space, or malformed metadata |
| `ERR_CORRUPT` | `-2` | Truncated input, out-of-bounds span, checksum/hash mismatch, or corrupt compressed stream |
| `ERR_NOSPC` | `-3` | Caller-supplied output buffer too small |
| `ERR_NOENT` | `-4` | Requested mip level does not exist (`mip_level >= mip_count`) |

## License

See [LICENSE](LICENSE).
