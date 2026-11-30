/* 由 bc_emit.px (M89-S3) 自动生成 — 字节码模块（VM 执行） */
#include "runtime.h"
#include "vm.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const PxBCModule s_mod;

static const PxK s_K[] = {
    {PXK_STR, 0, 0, "worker"},
    {PXK_STR, 0, 0, "threads_ok"},
    {PXK_STR, 0, 0, "of"},
    {PXK_STR, 0, 0, "W15 THREAD PROBE DONE"},
};

static const char* s_N[] = {
    "send",
    "recv",
};

static const char* s_G[] = {
    "worker",
    "main",
    "now_ms",
    "args",
    "len",
    "int",
    "chan",
    "spawn",
    "print",
    "str",
};

static const PxStructDef s_structs[] = {
};

static const PxInst s_bc_0[] = {
    {PXOP_UNINIT, 0, 2, 0, 0},
    {PXOP_UNINIT, 0, 3, 0, 0},
    {PXOP_SRCLINE, 0, 0, 7, 0},
    {PXOP_GETG, 0, 5, 2, 0},
    {PXOP_CALL, 0, 4, 5, 0},
    {PXOP_MOV, 0, 2, 4, 0},
    {PXOP_SRCLINE, 0, 0, 8, 0},
    {PXOP_GETG, 0, 7, 2, 0},
    {PXOP_CALL, 0, 6, 7, 0},
    {PXOP_MOV, 0, 8, 2, 0},
    {PXOP_SUB, 0, 6, 6, 8},
    {PXOP_IMM, 0, 9, 1500, 0},
    {PXOP_LT, 0, 6, 6, 9},
    {PXOP_JMPF, 0, 6, 4, 0},
    {PXOP_SRCLINE, 0, 0, 9, 0},
    {PXOP_IMM, 0, 10, 1, 0},
    {PXOP_MOV, 0, 3, 10, 0},
    {PXOP_JMP, 0, 0, -11, 0},
    {PXOP_SRCLINE, 0, 0, 10, 0},
    {PXOP_MOV, 0, 12, 1, 0},
    {PXOP_IMM, 0, 13, 1, 0},
    {PXOP_CALLM, 1, 11, 12, 0},
    {PXOP_RET0, 0, 0, 0, 0},
};
static const PxInst s_bc_1[] = {
    {PXOP_UNINIT, 0, 0, 0, 0},
    {PXOP_UNINIT, 0, 1, 0, 0},
    {PXOP_UNINIT, 0, 2, 0, 0},
    {PXOP_UNINIT, 0, 3, 0, 0},
    {PXOP_UNINIT, 0, 4, 0, 0},
    {PXOP_UNINIT, 0, 5, 0, 0},
    {PXOP_SRCLINE, 0, 0, 13, 0},
    {PXOP_GETG, 0, 7, 3, 0},
    {PXOP_CALL, 0, 6, 7, 0},
    {PXOP_MOV, 0, 0, 6, 0},
    {PXOP_SRCLINE, 0, 0, 14, 0},
    {PXOP_IMM, 0, 8, 200, 0},
    {PXOP_MOV, 0, 1, 8, 0},
    {PXOP_SRCLINE, 0, 0, 15, 0},
    {PXOP_GETG, 0, 10, 4, 0},
    {PXOP_MOV, 0, 11, 0, 0},
    {PXOP_CALL, 0, 9, 10, 1},
    {PXOP_IMM, 0, 12, 1, 0},
    {PXOP_GT, 0, 9, 9, 12},
    {PXOP_JMPF, 0, 9, 7, 0},
    {PXOP_SRCLINE, 0, 0, 16, 0},
    {PXOP_GETG, 0, 14, 5, 0},
    {PXOP_MOV, 0, 16, 0, 0},
    {PXOP_IMM, 0, 17, 1, 0},
    {PXOP_INDEX, 0, 15, 16, 17},
    {PXOP_CALL, 0, 13, 14, 1},
    {PXOP_MOV, 0, 1, 13, 0},
    {PXOP_SRCLINE, 0, 0, 17, 0},
    {PXOP_GETG, 0, 19, 6, 0},
    {PXOP_MOV, 0, 20, 1, 0},
    {PXOP_IMM, 0, 21, 8, 0},
    {PXOP_ADD, 0, 20, 20, 21},
    {PXOP_CALL, 0, 18, 19, 1},
    {PXOP_MOV, 0, 2, 18, 0},
    {PXOP_SRCLINE, 0, 0, 18, 0},
    {PXOP_IMM, 0, 22, 0, 0},
    {PXOP_MOV, 0, 3, 22, 0},
    {PXOP_SRCLINE, 0, 0, 19, 0},
    {PXOP_MOV, 0, 23, 3, 0},
    {PXOP_MOV, 0, 24, 1, 0},
    {PXOP_LT, 0, 23, 23, 24},
    {PXOP_JMPF, 0, 23, 12, 0},
    {PXOP_SRCLINE, 0, 0, 20, 0},
    {PXOP_GETG, 0, 26, 7, 0},
    {PXOP_LOADK, 0, 27, 0, 0},
    {PXOP_MOV, 0, 28, 3, 0},
    {PXOP_MOV, 0, 29, 2, 0},
    {PXOP_CALL, 0, 25, 26, 3},
    {PXOP_SRCLINE, 0, 0, 21, 0},
    {PXOP_MOV, 0, 30, 3, 0},
    {PXOP_IMM, 0, 31, 1, 0},
    {PXOP_ADD, 0, 30, 30, 31},
    {PXOP_MOV, 0, 3, 30, 0},
    {PXOP_JMP, 0, 0, -16, 0},
    {PXOP_SRCLINE, 0, 0, 22, 0},
    {PXOP_IMM, 0, 32, 0, 0},
    {PXOP_MOV, 0, 4, 32, 0},
    {PXOP_SRCLINE, 0, 0, 23, 0},
    {PXOP_MOV, 0, 33, 4, 0},
    {PXOP_MOV, 0, 34, 1, 0},
    {PXOP_LT, 0, 33, 33, 34},
    {PXOP_JMPF, 0, 33, 21, 0},
    {PXOP_SRCLINE, 0, 0, 24, 0},
    {PXOP_MOV, 0, 36, 2, 0},
    {PXOP_CALLM, 0, 35, 36, 1},
    {PXOP_MOV, 0, 5, 35, 0},
    {PXOP_SRCLINE, 0, 0, 25, 0},
    {PXOP_MOV, 0, 37, 5, 0},
    {PXOP_IMM, 0, 38, 1, 0},
    {PXOP_EQ, 0, 37, 37, 38},
    {PXOP_JMPF, 0, 37, 6, 0},
    {PXOP_SRCLINE, 0, 0, 26, 0},
    {PXOP_MOV, 0, 39, 4, 0},
    {PXOP_IMM, 0, 40, 1, 0},
    {PXOP_ADD, 0, 39, 39, 40},
    {PXOP_MOV, 0, 4, 39, 0},
    {PXOP_JMP, 0, 0, 5, 0},
    {PXOP_SRCLINE, 0, 0, 28, 0},
    {PXOP_MOV, 0, 41, 4, 0},
    {PXOP_IMM, 0, 42, 1, 0},
    {PXOP_ADD, 0, 41, 41, 42},
    {PXOP_MOV, 0, 4, 41, 0},
    {PXOP_JMP, 0, 0, -25, 0},
    {PXOP_SRCLINE, 0, 0, 29, 0},
    {PXOP_GETG, 0, 44, 8, 0},
    {PXOP_LOADK, 0, 45, 1, 0},
    {PXOP_GETG, 0, 49, 9, 0},
    {PXOP_MOV, 0, 50, 4, 0},
    {PXOP_CALL, 0, 46, 49, 1},
    {PXOP_LOADK, 0, 47, 2, 0},
    {PXOP_GETG, 0, 51, 9, 0},
    {PXOP_MOV, 0, 52, 1, 0},
    {PXOP_CALL, 0, 48, 51, 1},
    {PXOP_CALL, 0, 43, 44, 4},
    {PXOP_SRCLINE, 0, 0, 30, 0},
    {PXOP_GETG, 0, 54, 8, 0},
    {PXOP_LOADK, 0, 55, 3, 0},
    {PXOP_CALL, 0, 53, 54, 1},
    {PXOP_RET0, 0, 0, 0, 0},
};
static const PxInst s_bc_2[] = {
    {PXOP_SRCLINE, 0, 0, 32, 0},
    {PXOP_GETG, 0, 1, 1, 0},
    {PXOP_CALL, 0, 0, 1, 0},
    {PXOP_HALT, 0, 0, 0, 0},
};

static const PxVMFunc s_funcs[] = {
    {.name="worker", .arity=2, .ndefault=0, .nslots=14, .bc=s_bc_0, .nbc=23, .mod=&s_mod, .upvals=NULL},
    {.name="main", .arity=0, .ndefault=0, .nslots=56, .bc=s_bc_1, .nbc=99, .mod=&s_mod, .upvals=NULL},
    {.name="<top>", .arity=0, .ndefault=0, .nslots=2, .bc=s_bc_2, .nbc=4, .mod=&s_mod, .upvals=NULL},
};

static const PxBCModule s_mod = {
    .name="<module>", .K=s_K, .nK=4, .N=s_N, .nN=2,
    .G=s_G, .nG=10, .funcs=s_funcs, .nfuncs=3, .top_idx=2,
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

