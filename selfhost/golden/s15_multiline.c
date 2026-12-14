/* 由普贤 (PuXian) 编译器自动生成 — px build */
#include "runtime.h"
#include <string.h>
#include <stdio.h>


static LXValue fn_lookup(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("lookup");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "lookup", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "lookup", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue px_err_2_val = px_null();
    int px_err_2_proped = 0;
    px_srcpos("lookup", 8);
    return px_index(_v1, px_str("k"));
px_err_2:
    if (px_err_2_proped) return px_err_2_val;
    return px_null();
}

static LXValue fn_add3(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("add3");
    if (nargs < 3) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "add3", 3, nargs);
    if (nargs > 3) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "add3", 3, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue px_err_4_val = px_null();
    int px_err_4_proped = 0;
    px_srcpos("add3", 11);
    return px_add(px_add(_v1, _v2), _v3);
px_err_4:
    if (px_err_4_proped) return px_err_4_val;
    return px_null();
}

static LXValue fn_main(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("main");
    if (nargs > 0) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "main", 0, nargs);
    LXValue _v1 = px_uninit();
    LXValue _v2 = px_uninit();
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue px_err_7_val = px_null();
    int px_err_7_proped = 0;
    px_srcpos("main", 15);
    _v1 = px_list_n((LXValue[]){px_int(1LL), px_int(2LL), px_int(3LL)}, 3);
    px_srcpos("main", 20);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_call(px_get_global("len"), (LXValue[]){_v1}, 1)}, 1));
    px_srcpos("main", 22);
    _v2 = ({ LXValue _d = px_dict(); { LXValue _k = px_str("x"); LXValue _v = px_int(10LL); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("y"); LXValue _v = px_int(20LL); px_dict_set_checked(_d, _k, _v); } _d; });
    px_srcpos("main", 26);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_index(_v2, px_str("x")), px_index(_v2, px_str("y")))}, 1));
    px_srcpos("main", 28);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_call(px_get_global("add3"), (LXValue[]){px_int(1LL), px_int(2LL), px_int(3LL)}, 3)}, 1));
    px_srcpos("main", 33);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_call(px_get_global("max"), (LXValue[]){px_int(8LL), px_int(2LL)}, 2)}, 1));
    px_srcpos("main", 38);
    _v3 = px_tuple((LXValue[]){px_int(1LL), px_int(2LL)}, 2);
    px_srcpos("main", 42);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_index(_v3, px_int(0LL)), px_index(_v3, px_int(1LL)))}, 1));
    px_srcpos("main", 44);
    _v4 = px_list_n((LXValue[]){px_int(10LL), px_int(20LL), px_int(30LL), px_int(40LL)}, 4);
    px_srcpos("main", 45);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_index(_v4, px_int(2LL))}, 1));
    px_srcpos("main", 48);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_call(px_get_global("len"), (LXValue[]){px_slice(_v4, px_int(1LL), px_int(3LL), px_null())}, 1)}, 1));
    px_srcpos("main", 52);
    _v5 = ({ LXValue _t8 = px_list(0); LXValue _t9 = px_list_n((LXValue[]){px_int(1LL), px_int(2LL), px_int(3LL), px_int(4LL), px_int(5LL), px_int(6LL)}, 6); for (int _il1 = px_iter_prepare(_t9), _t11=0; _t11<_il1; _t11++) { px_iter_ck(_t9, _il1); LXValue _t10 = px_iter_at(_t9, px_int(_t11)); LXValue _cv12 = _t10; if (px_is_truthy(px_eq(px_mod(px_chk_uninit(_cv12, "x"), px_int(2LL)), px_int(0LL)))) { px_list_push(_t8, px_chk_uninit(_cv12, "x")); }  }  _t8; });
    px_srcpos("main", 56);
    (void)(px_call(px_get_global("print"), (LXValue[]){_v5}, 1));
    px_srcpos("main", 58);
    _v6 = px_call(px_get_global("lookup"), (LXValue[]){({ LXValue _d = px_dict(); { LXValue _k = px_str("k"); LXValue _v = px_list_n((LXValue[]){px_int(5LL), px_int(6LL)}, 2); px_dict_set_checked(_d, _k, _v); } _d; })}, 1);
    px_srcpos("main", 64);
    (void)(px_call(px_get_global("print"), (LXValue[]){_v6}, 1));
    px_srcpos("main", 66);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_call(px_get_global("len"), (LXValue[]){px_call(px_get_global("lookup"), (LXValue[]){({ LXValue _d = px_dict(); { LXValue _k = px_str("k"); LXValue _v = px_list_n((LXValue[]){px_int(7LL), px_int(8LL), px_int(9LL)}, 3); px_dict_set_checked(_d, _k, _v); } _d; })}, 1)}, 1)}, 1));
px_err_7:
    if (px_err_7_proped) return px_err_7_val;
    return px_null();
}

int main(int argc, char** argv) {
    px_args_init(argc, argv);
    px_register_builtins();
    px_set_global("lookup", px_func("lookup", fn_lookup, NULL));
    px_set_global("add3", px_func("add3", fn_add3, NULL));
    px_set_global("main", px_func("main", fn_main, NULL));
    { LXValue _r = fn_main(NULL, 0, NULL); int _code = 0;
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
      return px_exit_code_final(_code);   // M120（qg-issue 76 E1）
    }
}
