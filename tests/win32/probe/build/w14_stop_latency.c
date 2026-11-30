/* 由 bc_emit.px (M89-S3) 自动生成 — 字节码模块（VM 执行） */
#include "runtime.h"
#include "vm.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const PxBCModule s_mod;

static const PxK s_K[] = {
    {PXK_INT, 5000000, 0, NULL},
    {PXK_STR, 0, 0, "spin"},
    {PXK_INT, 200000, 0, NULL},
    {PXK_STR, 0, 0, "gc_ms"},
    {PXK_STR, 0, 0, "sum_ok"},
    {PXK_INT, 12499997500000, 0, NULL},
    {PXK_STR, 0, 0, "W14 LATENCY DONE"},
};

static const char* s_N[] = {
    "send",
    "recv",
};

static const char* s_G[] = {
    "spin",
    "main",
    "chan",
    "spawn",
    "now_ms",
    "gc",
    "print",
    "str",
};

static const PxStructDef s_structs[] = {
};

static const PxInst s_bc_0[] = {
    {PXOP_UNINIT, 0, 2, 0, 0},
    {PXOP_UNINIT, 0, 3, 0, 0},
    {PXOP_SRCLINE, 0, 0, 14, 0},
    {PXOP_IMM, 0, 4, 0, 0},
    {PXOP_MOV, 0, 2, 4, 0},
    {PXOP_SRCLINE, 0, 0, 15, 0},
    {PXOP_IMM, 0, 5, 0, 0},
    {PXOP_MOV, 0, 3, 5, 0},
    {PXOP_SRCLINE, 0, 0, 16, 0},
    {PXOP_MOV, 0, 6, 3, 0},
    {PXOP_LOADK, 0, 7, 0, 0},
    {PXOP_LT, 0, 6, 6, 7},
    {PXOP_JMPF, 0, 6, 11, 0},
    {PXOP_SRCLINE, 0, 0, 17, 0},
    {PXOP_MOV, 0, 8, 2, 0},
    {PXOP_MOV, 0, 9, 3, 0},
    {PXOP_ADD, 0, 8, 8, 9},
    {PXOP_MOV, 0, 2, 8, 0},
    {PXOP_SRCLINE, 0, 0, 18, 0},
    {PXOP_MOV, 0, 10, 3, 0},
    {PXOP_IMM, 0, 11, 1, 0},
    {PXOP_ADD, 0, 10, 10, 11},
    {PXOP_MOV, 0, 3, 10, 0},
    {PXOP_JMP, 0, 0, -15, 0},
    {PXOP_SRCLINE, 0, 0, 19, 0},
    {PXOP_MOV, 0, 13, 1, 0},
    {PXOP_MOV, 0, 14, 2, 0},
    {PXOP_CALLM, 1, 12, 13, 0},
    {PXOP_RET0, 0, 0, 0, 0},
};
static const PxInst s_bc_1[] = {
    {PXOP_UNINIT, 0, 0, 0, 0},
    {PXOP_UNINIT, 0, 1, 0, 0},
    {PXOP_UNINIT, 0, 2, 0, 0},
    {PXOP_UNINIT, 0, 3, 0, 0},
    {PXOP_UNINIT, 0, 4, 0, 0},
    {PXOP_UNINIT, 0, 5, 0, 0},
    {PXOP_SRCLINE, 0, 0, 22, 0},
    {PXOP_GETG, 0, 7, 2, 0},
    {PXOP_IMM, 0, 8, 2, 0},
    {PXOP_CALL, 0, 6, 7, 1},
    {PXOP_MOV, 0, 0, 6, 0},
    {PXOP_SRCLINE, 0, 0, 23, 0},
    {PXOP_GETG, 0, 10, 3, 0},
    {PXOP_LOADK, 0, 11, 1, 0},
    {PXOP_IMM, 0, 12, 1, 0},
    {PXOP_MOV, 0, 13, 0, 0},
    {PXOP_CALL, 0, 9, 10, 3},
    {PXOP_SRCLINE, 0, 0, 25, 0},
    {PXOP_IMM, 0, 14, 0, 0},
    {PXOP_MOV, 0, 1, 14, 0},
    {PXOP_SRCLINE, 0, 0, 26, 0},
    {PXOP_IMM, 0, 15, 0, 0},
    {PXOP_MOV, 0, 2, 15, 0},
    {PXOP_SRCLINE, 0, 0, 27, 0},
    {PXOP_MOV, 0, 16, 2, 0},
    {PXOP_LOADK, 0, 17, 2, 0},
    {PXOP_LT, 0, 16, 16, 17},
    {PXOP_JMPF, 0, 16, 11, 0},
    {PXOP_SRCLINE, 0, 0, 28, 0},
    {PXOP_MOV, 0, 18, 1, 0},
    {PXOP_MOV, 0, 19, 2, 0},
    {PXOP_ADD, 0, 18, 18, 19},
    {PXOP_MOV, 0, 1, 18, 0},
    {PXOP_SRCLINE, 0, 0, 29, 0},
    {PXOP_MOV, 0, 20, 2, 0},
    {PXOP_IMM, 0, 21, 1, 0},
    {PXOP_ADD, 0, 20, 20, 21},
    {PXOP_MOV, 0, 2, 20, 0},
    {PXOP_JMP, 0, 0, -15, 0},
    {PXOP_SRCLINE, 0, 0, 30, 0},
    {PXOP_GETG, 0, 23, 4, 0},
    {PXOP_CALL, 0, 22, 23, 0},
    {PXOP_MOV, 0, 3, 22, 0},
    {PXOP_SRCLINE, 0, 0, 31, 0},
    {PXOP_GETG, 0, 25, 5, 0},
    {PXOP_CALL, 0, 24, 25, 0},
    {PXOP_SRCLINE, 0, 0, 32, 0},
    {PXOP_GETG, 0, 27, 4, 0},
    {PXOP_CALL, 0, 26, 27, 0},
    {PXOP_MOV, 0, 4, 26, 0},
    {PXOP_SRCLINE, 0, 0, 33, 0},
    {PXOP_GETG, 0, 29, 6, 0},
    {PXOP_LOADK, 0, 30, 3, 0},
    {PXOP_GETG, 0, 32, 7, 0},
    {PXOP_MOV, 0, 33, 4, 0},
    {PXOP_MOV, 0, 34, 3, 0},
    {PXOP_SUB, 0, 33, 33, 34},
    {PXOP_CALL, 0, 31, 32, 1},
    {PXOP_CALL, 0, 28, 29, 2},
    {PXOP_SRCLINE, 0, 0, 34, 0},
    {PXOP_MOV, 0, 36, 0, 0},
    {PXOP_CALLM, 0, 35, 36, 1},
    {PXOP_MOV, 0, 5, 35, 0},
    {PXOP_SRCLINE, 0, 0, 35, 0},
    {PXOP_GETG, 0, 38, 6, 0},
    {PXOP_LOADK, 0, 39, 4, 0},
    {PXOP_GETG, 0, 41, 7, 0},
    {PXOP_MOV, 0, 42, 5, 0},
    {PXOP_LOADK, 0, 43, 5, 0},
    {PXOP_EQ, 0, 42, 42, 43},
    {PXOP_CALL, 0, 40, 41, 1},
    {PXOP_CALL, 0, 37, 38, 2},
    {PXOP_SRCLINE, 0, 0, 36, 0},
    {PXOP_GETG, 0, 45, 6, 0},
    {PXOP_LOADK, 0, 46, 6, 0},
    {PXOP_CALL, 0, 44, 45, 1},
    {PXOP_RET0, 0, 0, 0, 0},
};
static const PxInst s_bc_2[] = {
    {PXOP_SRCLINE, 0, 0, 38, 0},
    {PXOP_GETG, 0, 1, 1, 0},
    {PXOP_CALL, 0, 0, 1, 0},
    {PXOP_HALT, 0, 0, 0, 0},
};

static const PxVMFunc s_funcs[] = {
    {.name="spin", .arity=2, .ndefault=0, .nslots=15, .bc=s_bc_0, .nbc=29, .mod=&s_mod, .upvals=NULL},
    {.name="main", .arity=0, .ndefault=0, .nslots=47, .bc=s_bc_1, .nbc=77, .mod=&s_mod, .upvals=NULL},
    {.name="<top>", .arity=0, .ndefault=0, .nslots=2, .bc=s_bc_2, .nbc=4, .mod=&s_mod, .upvals=NULL},
};

static const PxBCModule s_mod = {
    .name="<module>", .K=s_K, .nK=7, .N=s_N, .nN=2,
    .G=s_G, .nG=8, .funcs=s_funcs, .nfuncs=3, .top_idx=2,
    .structs=s_structs, .nstructs=0,
};

int main(int argc, char** argv) {
    px_args_init(argc, argv);
    px_register_builtins();
    px_gc_set_precise(1);   // M92-S2d：VM 轨产物默认 precise 精确根面（退役保守栈扫描；C 轨逃生舱产物不插此调用 → conservative）
    LXValue _r = px_vm_run_module(px_vm_state(), &s_mod);
    int _code = 0;
    if (px_is_result(_r)) {
        if (!px_result_ok(_r)) {
            fprintf(stderr, "错误: %s\n", px_to_string(px_result_unwrap(_r)));
            _code = 1;
        } else {
            LXValue _uv = px_result_unwrap(_r);
            if (_uv.type == PX_INT) _code = (int)_uv.as.i;
        }
    } else if (_r.type == PX_INT) {
        _code = (int)_r.as.i;
    }
    if (getenv("PX_BC_DUMP")) {
        int _i;
        for (_i = 0; _i < (int)s_mod.nG; _i++) {
            LXValue _v = px_get_global(s_mod.G[_i]);
            if (_v.type != PX_FUNC && _v.type != PX_NATIVE)
                printf("%s=%s\n", s_mod.G[_i], px_to_string(_v));
        }
    }
    return px_exit_code_final(_code);   // M120（qg-issue 76 E1）：协程隔离错误 → 退出码非 0
}

