// tests/host_test.asm — Dual-Arch + macOS (sysv_x64, aapcs64, darwin_a64) Test Runner for TEX1

if_abi darwin_a64
    org 0x100000000
    import "std/macho64_exe.asm" as mo_exe
    import "std/abi/darwin.asm" as dsys
else
    org 0x400000
    import "std/elf64_exe.asm" as elf_exe
    import "std/abi/linux.asm" as lsys
end
import "std/os/io.asm" as osio
import "std/mem.asm" as smem
import "std/hash/crc32c.asm" as crc32c
import "std/crypto/blake3.asm" as blake3
import "std/compress/lz4.asm" as lz4
import "std/compress/zstd.asm" as zstd
import "tex/tex.asm" as tex
import "tex/tex_mip.asm" as tex_mip
import "tex/tex_codec.asm" as tex_codec
import "tests/test_core.asm" as tc

ehdr:
if_abi darwin_a64
    emit mo_exe.hdr_minimal_bss(entry=_start, base=ehdr, text_end=text_end, file_end=file_end, bss_size=bss_end - bss_start)
else
    emit elf_exe.wx(entry=_start, text_end=text_end, mem_end=bss_end)
end

// ---- Contracts ----

contract print_str
    inputs    abi.arg0, abi.arg1
    outputs   none
    clobbers  abi.volatile_gp, flags
    stack_net 0
end

contract run_case
    inputs    abi.arg0, abi.arg1, abi.arg2
    outputs   none
    clobbers  abi.volatile_gp, flags
    stack_net 0
end

contract host_main
    inputs    none
    outputs   abi.ret0
    clobbers  abi.volatile, flags
    stack_net 0
end

// ---- Entry Point ----

align 16
_start:
if_abi darwin_a64
    bl host_main
    mov x16, dsys.SYS_EXIT
    svc 0x80
    brk 0
elseif_arch aarch64
    bl host_main
    mov x8, lsys.SYS_EXIT_GROUP
    svc 0
    brk 0
else
    and rsp, -16
    call host_main
    mov rdi, rax
    mov eax, lsys.SYS_EXIT_GROUP
    syscall
    ud2
end

// ---- Helpers ----

align 16
print_str:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        frame save abi.lr, align 16
            a2 := a1
            a1 := a0
            a0 = osio.STDOUT_FD
            invoke osio.write_all
        end
        ret
    end

// run_case(arg0=name, arg1=name_len, arg2=rc)
align 16
run_case:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let t0 @ abi.t0, t1 @ abi.t1
        let s_name @ abi.s0, s_nlen @ abi.s1, s_rc @ abi.s2
        frame save abi.lr, abi.s0, abi.s1, abi.s2, align 16
            s_name := a0
            s_nlen := a1
            s_rc   := a2
            if s_rc == 0 then
                addr @a0, s_pass
                a1 = 6
                invoke print_str
                a0 := s_name
                a1 := s_nlen
                invoke print_str
                addr @a0, s_nl
                a1 = 1
                invoke print_str
                addr @t0, n_pass
                t1 = mem64[t0]
                t1 += 1
                mem64[t0] = t1
            else
                // Format 3-digit decimal rc into rc_buf (" [rc=000]")
                addr @t0, rc_buf
                t1 = 32
                mem8[t0] = t1
                t1 = 91
                mem8[t0 + 1] = t1
                t1 = 114
                mem8[t0 + 2] = t1
                t1 = 99
                mem8[t0 + 3] = t1
                t1 = 61
                mem8[t0 + 4] = t1
                // hundreds, tens, ones of s_rc
                a0 := s_rc
                a1 = 48
                while a0 >=u 100 do
                    a0 -= 100
                    a1 += 1
                end
                mem8[t0 + 5] = a1
                a1 = 48
                while a0 >=u 10 do
                    a0 -= 10
                    a1 += 1
                end
                mem8[t0 + 6] = a1
                a0 += 48
                mem8[t0 + 7] = a0
                t1 = 93
                mem8[t0 + 8] = t1

                addr @a0, s_fail
                a1 = 6
                invoke print_str
                a0 := s_name
                a1 := s_nlen
                invoke print_str
                addr @a0, rc_buf
                a1 = 9
                invoke print_str
                addr @a0, s_nl
                a1 = 1
                invoke print_str
                addr @t0, n_fail
                t1 = mem64[t0]
                t1 += 1
                mem64[t0] = t1
            end
        end
        ret
    end

align 16
host_main:
    do
        let a0 @ abi.arg0, a1 @ abi.arg1, a2 @ abi.arg2
        let r0 @ abi.ret0
        let t0 @ abi.t0, t1 @ abi.t1
        frame save abi.lr, align 16
            addr @t0, n_pass
            t1 = 0
            mem64[t0] = t1
            addr @t0, n_fail
            mem64[t0] = t1

            // 1. mip_layout matrix
            invoke tc.test_mip_layout
            a2 := r0
            addr @a0, tn_1
            movi @a1, tn_1_e - tn_1
            invoke run_case

            // 2. BC7 sRGB 2D 3-mip round-trip (ZSTD + LZ4 + NONE) + determinism + Page-0
            addr @a0, workspace
            invoke tc.test_bc7_srgb_roundtrip
            a2 := r0
            addr @a0, tn_2
            movi @a1, tn_2_e - tn_2
            invoke run_case

            // 3. BC5 linear normal map + default page_shift=14 (16 KiB)
            addr @a0, workspace
            invoke tc.test_bc5_normal_roundtrip
            a2 := r0
            addr @a0, tn_3
            movi @a1, tn_3_e - tn_3
            invoke run_case

            // 4. CUBEMAP (6 faces) round-trip
            addr @a0, workspace
            invoke tc.test_cubemap_roundtrip
            a2 := r0
            addr @a0, tn_4
            movi @a1, tn_4_e - tn_4
            invoke run_case

            // 5. 3D volume (depth >> m) + unaligned +3 byte buffer parse
            addr @a0, workspace
            invoke tc.test_3d_and_unaligned
            a2 := r0
            addr @a0, tn_5
            movi @a1, tn_5_e - tn_5
            invoke run_case

            // 6. Full negative adversarial matrix
            addr @a0, workspace
            invoke tc.test_adversarial_matrix
            a2 := r0
            addr @a0, tn_6
            movi @a1, tn_6_e - tn_6
            invoke run_case

            // 7. Semantic mip generation (sRGB albedo, linear, normal, alpha coverage)
            addr @a0, workspace
            invoke tc.test_semantic_mips
            a2 := r0
            addr @a0, tn_7
            movi @a1, tn_7_e - tn_7
            invoke run_case

            // 8. Native GPU block codecs (BC1/BC3/BC4/BC5/BC7/ASTC_4X4) + TEX1 round-trip
            addr @a0, workspace
            invoke tc.test_gpu_codecs_and_tex1
            a2 := r0
            addr @a0, tn_8
            movi @a1, tn_8_e - tn_8
            invoke run_case

            addr @t0, n_fail
            t1 = mem64[t0]
            if t1 == 0 then
                addr @a0, s_all_ok
                movi @a1, s_all_ok_e - s_all_ok
                invoke print_str
                r0 = 0
            else
                addr @a0, s_some_fail
                movi @a1, s_some_fail_e - s_some_fail
                invoke print_str
                r0 = 1
            end
        end
        ret
    end

// ---- Emitted Library & Test Regions ----

emit osio.text
emit smem.text
emit crc32c.text
emit blake3.text
emit lz4.text
emit zstd.text
emit tex.text
emit tex_mip.text
emit tex_codec.text
emit tc.text

align 16
emit crc32c.rodata

s_pass:      byte "PASS: "
s_fail:      byte "FAIL: "
s_nl:        byte 10
s_all_ok:    byte "ALL TEX1 TESTS PASSED (8/8)\n"
s_all_ok_e:
s_some_fail: byte "TEX1 TEST SUITE FAILED\n"
s_some_fail_e:

tn_1: byte "1. mip_layout matrix (BC1..BC7, ASTC, RGBA8/16F/SNORM, 2D/Array/Cube/3D, overflow)"
tn_1_e:
tn_2: byte "2. BC7 sRGB 2D 3-mip round-trip (NONE + LZ4 + ZSTD) + Page-0 + determinism"
tn_2_e:
tn_3: byte "3. BC5 linear normal map (NORMAL_DERIVE_Z, default page_shift=14)"
tn_3_e:
tn_4: byte "4. CUBEMAP 6-face round-trip (BC1 sRGB, LZ4 + NONE)"
tn_4_e:
tn_5: byte "5. 3D volume (depth >> m) round-trip + unaligned +3 byte parse"
tn_5_e:
tn_6: byte "6. Negative adversarial matrix (color-space, cube, wrap, NaN/Inf, order, align, flags, CRC/BLAKE3, bounds)"
tn_6_e:
tn_7: byte "7. Semantic mip generation (sRGB EOTF/OETF, premul alpha, normal renorm/Z-derive, NPOT, alpha coverage)"
tn_7_e:
tn_8: byte "8. Native GPU block codecs (BC1/BC3/BC4/BC5/BC7/ASTC_4X4) + NPOT PSNR + Void-Extent + punch-through + TEX1"
tn_8_e:

text_end:
if_abi darwin_a64
    align 0x4000
else
    align 0x1000
end
file_end:

region bss, address=file_end
bss_start:
    workspace: reserve u8[tc.TestWorkspace.SIZE], align=16
    rc_buf:    reserve u8[16], align=8
    n_pass:    reserve u64, align=8
    n_fail:    reserve u64, align=8
bss_end:
end
