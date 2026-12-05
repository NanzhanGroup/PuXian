W51 -- ONNX on Windows: parse surface + op surface, real box
============================================================

WHY
---
docs/PORTING_WINDOWS.md 3.3 (D layer) said onnx is pure C (no onnxruntime)
and therefore "compiles on Windows, op coverage / perf not yet measured on a
real box".  The P3 row still listed ONNX as "not done".  W51 closes the
functional half of that gap: everything except performance now has a real-box
verdict taken on hongfuyuan (Windows 10 19045, ACP=936, 4 logical cores).

WHAT WAS RUN
------------
SDK      PuXianWin-0.3.15-x86_64 (px.cmd 0.3.15, pxc/pxi 0.2.454)
toolchain zig 0.16.0 (D:\GreenApp\zig-x86_64-windows-0.16.0)

A. examples/m156_onnx -- parse surface (16 constructed models)
   onnx_dump.px -> build\onnx_dump.exe   3,431,936 B
     positive 12/12  rc=0, JSON written
     negative  4/4   rc=3 + "ONNX-ERR"
       t10_nograph / t11_truncated / t12_field0 / t16_rank9
     head16  t01 W   = 0000803f000000400000404000008040   (matches Linux)
     head16  t04 f16 = 003c00c0                           (matches Linux)
     three-track: VM JSON == interpreter JSON, byte for byte
       both sha256 = 56afb1050c9ecc83e9bd4f5dab715e...
   Verdict on Linux side: python3 tools/onnx_ref.py --triple  ->  12/12 PASS
   (constructed truth <-> independent protobuf decoder <-> Windows C output)

B. examples/m308_onnx_ops -- run surface (S4 ops)
   onnx_exec.px -> build\onnx_exec.exe   3,431,936 B
     positive 5/5  rc=0 "M308-RUN-OK"  (e13_s4_ops / e14_rms_axis_eps /
                                       e15_trilu_alias / e16_kv_decode / e17_rope)
     negative 7/7  rc=4 "RUN-ERR", each naming ITS OWN op
       ScatterND x4 (oob / updates len / k>rank / dtype)
       Gelu (approximate=relu) / RMSNormalization x2 (axis oob / scale len)
   Four judge legs, all run on Linux against the JSON produced on Windows:
     3a triple-compare (exec_ref.py)      5/5 green, 11 ops covered
     3b recompute leg  (ops_ref.py)       12 items, max abs err 2.23e-07 (<1e-6)
     3c gelu tiers     (gelu_tiers.py)    erf vs tanh separable, min gap 1.72e-05
     3d kv equivalence (kv_equiv.py)      incremental == full-length, 6/6 exact;
                                          write really landed in slot 2

REPRODUCE
---------
1) unpack the SDK and both example trees:
     tar -xzf m156_onnx.tgz        -C D:\tmp\w51
     tar -xzf m308_onnx_ops.tgz    -C D:\tmp\w51
2) run:
     w51-onnx.cmd  <sdk_dir>  <work_dir>
   it builds both drivers, runs 16 + 5 + 7 cases, and packs
   %WORK%\w51-onnx-out.tgz
3) on the Linux side:
     cd examples/m308_onnx_ops
     M157_GRAPHS=.../models/graphs.json  M157_FEEDS_DIR=.../models/feeds \
     M157_EXPECTED=.../models/expected.json \
       python3 ../m157_onnx_exec/tools/exec_ref.py <c_dir>
     python3 tools/ops_ref.py <c_dir>
     python3 tools/gelu_tiers.py <c_dir>/e13_s4_ops.json models/feeds/e13_s4_ops.json
     python3 tools/kv_equiv.py <c_dir>

GOTCHA FOUND ON THE WAY (W51 finding)
-------------------------------------
The interpreter takes the SCRIPT AS THE LAST ARGUMENT
(selfhost/interp.px uses a[len(a)-1]).  tools/px on Linux re-orders for you
(M106-S4); tools/win32/px.cmd does not -- it still runs

    pxi.exe "%SRC%" !REST!

so "px run prog.px data.txt" on Windows makes pxi try to open data.txt as
source and die with the misleading "io: 读取文件失败 data.txt" (line 328).
Symptom and root cause are unrelated, exactly the trap M106-S4 documented on
the Linux side.  Until the patch lands, call

    pxi.exe  <data...>  script.px

directly, or use a compiled exe (build + run the .exe) which is unaffected.

NOT IN SCOPE / STILL OPEN
-------------------------
- performance (this box is 4 cores; no load testing per instruction)
- real third-party models (m311/m315 need downloads) -- not run here
- ONNX quant surface (examples/m306_onnx_quant) -- not run this round

ADDENDUM -- ONNX quant surface (examples/m306_onnx_quant), same session
-----------------------------------------------------------------------
SDK: same 0.3.15 + zig 0.16.0.  quant_exec.px -> quant_exec.exe 3,431,936 B.

positive 27/27 rc=0     (q01..q23 quant ops + c01..c04 fp16/bf16 read/write)
negative 14/14 rc=4     every message names ITS OWN op and gives a real reason
judge on Linux          python3 tools/quant_ref.py <c_dir> models/spec.json \
                          models/expected.json models/feeds
                        -> M306-REF: 27 OK / 0 BAD

RUN TRAP (cost me one wrong round):
  the negatives do NOT use models/neg/<name>.json -- that file does not exist.
  verify.sh feeds ALL negatives the same empty json:
      models/feeds/q01_dq_u8_pertensor.json
  Feeding per-name paths makes all 14 die with "io: 读取文件失败 <name>.json",
  which looks like 14 failures but is a driver-side mistake, not a product bug.

Coverage still open: real third-party models (m311/m315 need downloads).
