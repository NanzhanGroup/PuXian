/* 由 bc_emit.px (M89-S3) 自动生成 — 字节码模块（VM 执行） */
#include "runtime.h"
#include "vm.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const PxBCModule s_mod;

static const PxK s_K[] = {
    {PXK_STR, 0, 0, "status"},
    {PXK_STR, 0, 0, "body"},
    {PXK_STR, 0, 0, "ok"},
    {PXK_STR, 0, 0, "headers"},
    {PXK_STR, 0, 0, "Content-Type"},
    {PXK_STR, 0, 0, "text/plain"},
    {PXK_STR, 0, 0, "Connection"},
    {PXK_STR, 0, 0, "keep-alive"},
    {PXK_STR, 0, 0, "W15-SRV-READY"},
};

static const char* s_N[] = {
};

static const char* s_G[] = {
    "handler",
    "main",
    "print",
    "http_serve",
};

static const PxStructDef s_structs[] = {
};

static const PxInst s_bc_0[] = {
    {PXOP_SRCLINE, 0, 0, 6, 0},
    {PXOP_LOADK, 0, 2, 0, 0},
    {PXOP_IMM, 0, 3, 200, 0},
    {PXOP_LOADK, 0, 4, 1, 0},
    {PXOP_LOADK, 0, 5, 2, 0},
    {PXOP_LOADK, 0, 6, 3, 0},
    {PXOP_LOADK, 0, 8, 4, 0},
    {PXOP_LOADK, 0, 9, 5, 0},
    {PXOP_LOADK, 0, 10, 6, 0},
    {PXOP_LOADK, 0, 11, 7, 0},
    {PXOP_NEWDICT, 0, 7, 8, 2},
    {PXOP_NEWDICT, 0, 1, 2, 3},
    {PXOP_RET, 0, 1, 0, 0},
    {PXOP_RET0, 0, 0, 0, 0},
};
static const PxInst s_bc_1[] = {
    {PXOP_SRCLINE, 0, 0, 9, 0},
    {PXOP_GETG, 0, 1, 2, 0},
    {PXOP_LOADK, 0, 2, 8, 0},
    {PXOP_CALL, 0, 0, 1, 1},
    {PXOP_SRCLINE, 0, 0, 10, 0},
    {PXOP_GETG, 0, 4, 3, 0},
    {PXOP_IMM, 0, 5, 18091, 0},
    {PXOP_GETG, 0, 6, 0, 0},
    {PXOP_CALL, 0, 3, 4, 2},
    {PXOP_RET0, 0, 0, 0, 0},
};
static const PxInst s_bc_2[] = {
    {PXOP_SRCLINE, 0, 0, 12, 0},
    {PXOP_GETG, 0, 1, 1, 0},
    {PXOP_CALL, 0, 0, 1, 0},
    {PXOP_HALT, 0, 0, 0, 0},
};

static const PxVMFunc s_funcs[] = {
    {.name="handler", .arity=1, .ndefault=0, .nslots=12, .bc=s_bc_0, .nbc=14, .mod=&s_mod, .upvals=NULL},
    {.name="main", .arity=0, .ndefault=0, .nslots=7, .bc=s_bc_1, .nbc=10, .mod=&s_mod, .upvals=NULL},
    {.name="<top>", .arity=0, .ndefault=0, .nslots=2, .bc=s_bc_2, .nbc=4, .mod=&s_mod, .upvals=NULL},
};

static const PxBCModule s_mod = {
    .name="<module>", .K=s_K, .nK=9, .N=s_N, .nN=0,
    .G=s_G, .nG=4, .funcs=s_funcs, .nfuncs=3, .top_idx=2,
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

