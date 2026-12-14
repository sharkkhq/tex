// tests/exe_smoke.asm — Dual-Arch EXE1 Smoke Binary importing tex/tex.asm

import "std/mem.asm" as smem
import "std/hash/crc32c.asm" as crc32c
import "std/crypto/blake3.asm" as blake3
import "std/compress/lz4.asm" as lz4
import "std/compress/zstd.asm" as zstd
import "tex/tex.asm" as tex

export _start

region rodata, alloc, align=16
    emit crc32c.rodata
end

region bss, write, nobits, align=16
    smoke_query:  reserve u8[tex.TexMipQuery.SIZE]
    smoke_layout: reserve u8[tex.TexMipLayout.SIZE]
end

region text, exec, align=16
_start:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1
        let t0 @ abi.t0
        frame save abi.lr, align 16
            addr @a0, smoke_query
            t0 = tex.TEX_FMT_BC7
            mem16[a0 + tex.TexMipQuery.pixel_format] = t0
            t0 = tex.TEX_DIM_2D
            mem8[a0 + tex.TexMipQuery.dimension] = t0
            t0 = 0
            mem8[a0 + tex.TexMipQuery.mip_level] = t0
            t0 = 16
            mem32[a0 + tex.TexMipQuery.width] = t0
            mem32[a0 + tex.TexMipQuery.height] = t0
            t0 = 1
            mem32[a0 + tex.TexMipQuery.depth_or_layers] = t0

            addr @a1, smoke_layout
            invoke tex.mip_layout
        end
        ret
    end
    emit smem.text
    emit crc32c.text
    emit blake3.text
    emit lz4.text
    emit zstd.text
    emit tex.text
end
