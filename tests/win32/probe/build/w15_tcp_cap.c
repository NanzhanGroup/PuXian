/* 由 bc_emit.px (M89-S3) 自动生成 — 字节码模块（VM 执行） */
#include "runtime.h"
#include "vm.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const PxBCModule s_mod;

static const PxK s_K[] = {
    {PXK_STR, 0, 0, "pong\n"},
    {PXK_STR, 0, 0, "W15-TCP-READY"},
    {PXK_STR, 0, 0, "serve_one"},
    {PXK_STR, 0, 0, "W15 TCP PROBE DONE"},
};

static const char* s_N[] = {
};

static const char* s_G[] = {
    "serve_one",
    "main",
    "tcp_recv",
    "len",
    "tcp_send",
    "now_ms",
    "tcp_close",
    "tcp_listen",
    "print",
    "tcp_accept",
    "spawn",
    "str",
};

static const PxStructDef s_structs[] = {
};

static const PxInst s_bc_0[] = {
    {PXOP_UNINIT, 0, 1, 0, 0},
    {PXOP_UNINIT, 0, 2, 0, 0},
    {PXOP_UNINIT, 0, 3, 0, 0},
    {PXOP_SRCLINE, 0, 0, 7, 0},
    {PXOP_GETG, 0, 5, 2, 0},
    {PXOP_MOV, 0, 6, 0, 0},
    {PXOP_IMM, 0, 7, 1024, 0},
    {PXOP_CALL, 0, 4, 5, 2},
    {PXOP_MOV, 0, 1, 4, 0},
    {PXOP_SRCLINE, 0, 0, 8, 0},
    {PXOP_GETG, 0, 9, 3, 0},
    {PXOP_MOV, 0, 10, 1, 0},
    {PXOP_CALL, 0, 8, 9, 1},
    {PXOP_IMM, 0, 11, 0, 0},
    {PXOP_GT, 0, 8, 8, 11},
    {PXOP_JMPF, 0, 8, 5, 0},
    {PXOP_SRCLINE, 0, 0, 9, 0},
    {PXOP_GETG, 0, 13, 4, 0},
    {PXOP_MOV, 0, 14, 0, 0},
    {PXOP_LOADK, 0, 15, 0, 0},
    {PXOP_CALL, 0, 12, 13, 2},
    {PXOP_SRCLINE, 0, 0, 10, 0},
    {PXOP_GETG, 0, 17, 5, 0},
    {PXOP_CALL, 0, 16, 17, 0},
    {PXOP_MOV, 0, 2, 16, 0},
    {PXOP_SRCLINE, 0, 0, 11, 0},
    {PXOP_GETG, 0, 19, 5, 0},
    {PXOP_CALL, 0, 18, 19, 0},
    {PXOP_MOV, 0, 20, 2, 0},
    {PXOP_SUB, 0, 18, 18, 20},
    {PXOP_IMM, 0, 21, 3000, 0},
    {PXOP_LT, 0, 18, 18, 21},
    {PXOP_JMPF, 0, 18, 4, 0},
    {PXOP_SRCLINE, 0, 0, 12, 0},
    {PXOP_IMM, 0, 22, 1, 0},
    {PXOP_MOV, 0, 3, 22, 0},
    {PXOP_JMP, 0, 0, -11, 0},
    {PXOP_SRCLINE, 0, 0, 13, 0},
    {PXOP_GETG, 0, 24, 6, 0},
    {PXOP_MOV, 0, 25, 0, 0},
    {PXOP_CALL, 0, 23, 24, 1},
    {PXOP_RET0, 0, 0, 0, 0},
};
static const PxInst s_bc_1[] = {
    {PXOP_UNINIT, 0, 0, 0, 0},
    {PXOP_UNINIT, 0, 1, 0, 0},
    {PXOP_UNINIT, 0, 2, 0, 0},
    {PXOP_SRCLINE, 0, 0, 16, 0},
    {PXOP_GETG, 0, 4, 7, 0},
    {PXOP_IMM, 0, 5, 18092, 0},
    {PXOP_CALL, 0, 3, 4, 1},
    {PXOP_MOV, 0, 0, 3, 0},
    {PXOP_SRCLINE, 0, 0, 17, 0},
    {PXOP_GETG, 0, 7, 8, 0},
    {PXOP_LOADK, 0, 8, 1, 0},
    {PXOP_CALL, 0, 6, 7, 1},
    {PXOP_SRCLINE, 0, 0, 18, 0},
    {PXOP_IMM, 0, 9, 0, 0},
    {PXOP_MOV, 0, 1, 9, 0},
    {PXOP_SRCLINE, 0, 0, 19, 0},
    {PXOP_MOV, 0, 10, 1, 0},
    {PXOP_IMM, 0, 11, 2000, 0},
    {PXOP_LT, 0, 10, 10, 11},
    {PXOP_JMPF, 0, 10, 21, 0},
    {PXOP_SRCLINE, 0, 0, 20, 0},
    {PXOP_GETG, 0, 13, 9, 0},
    {PXOP_MOV, 0, 14, 0, 0},
    {PXOP_CALL, 0, 12, 13, 1},
    {PXOP_MOV, 0, 2, 12, 0},
    {PXOP_SRCLINE, 0, 0, 21, 0},
    {PXOP_MOV, 0, 15, 2, 0},
    {PXOP_IMM, 0, 16, 0, 0},
    {PXOP_GE, 0, 15, 15, 16},
    {PXOP_JMPF, 0, 15, 10, 0},
    {PXOP_SRCLINE, 0, 0, 22, 0},
    {PXOP_GETG, 0, 18, 10, 0},
    {PXOP_LOADK, 0, 19, 2, 0},
    {PXOP_MOV, 0, 20, 2, 0},
    {PXOP_CALL, 0, 17, 18, 2},
    {PXOP_SRCLINE, 0, 0, 23, 0},
    {PXOP_MOV, 0, 21, 1, 0},
    {PXOP_IMM, 0, 22, 1, 0},
    {PXOP_ADD, 0, 21, 21, 22},
    {PXOP_MOV, 0, 1, 21, 0},
    {PXOP_JMP, 0, 0, -25, 0},
    {PXOP_SRCLINE, 0, 0, 24, 0},
    {PXOP_GETG, 0, 24, 8, 0},
    {PXOP_LOADK, 0, 25, 3, 0},
    {PXOP_GETG, 0, 27, 11, 0},
    {PXOP_MOV, 0, 28, 1, 0},
    {PXOP_CALL, 0, 26, 27, 1},
    {PXOP_CALL, 0, 23, 24, 2},
    {PXOP_RET0, 0, 0, 0, 0},
};
static const PxInst s_bc_2[] = {
    {PXOP_SRCLINE, 0, 0, 26, 0},
    {PXOP_GETG, 0, 1, 1, 0},
    {PXOP_CALL, 0, 0, 1, 0},
    {PXOP_HALT, 0, 0, 0, 0},
};

static const PxVMFunc s_funcs[] = {
    {.name="serve_one", .arity=1, .ndefault=0, .nslots=26, .bc=s_bc_0, .nbc=42, .mod=&s_mod, .upvals=NULL},
    {.name="main", .arity=0, .ndefault=0, .nslots=29, .bc=s_bc_1, .nbc=49, .mod=&s_mod, .upvals=NULL},
    {.name="<top>", .arity=0, .ndefault=0, .nslots=2, .bc=s_bc_2, .nbc=4, .mod=&s_mod, .upvals=NULL},
};

static const PxBCModule s_mod = {
    .name="<module>", .K=s_K, .nK=4, .N=s_N, .nN=0,
    .G=s_G, .nG=12, .funcs=s_funcs, .nfuncs=3, .top_idx=2,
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

