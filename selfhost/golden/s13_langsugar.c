/* 由普贤 (PuXian) 编译器自动生成 — px build */
#include "runtime.h"
#include <string.h>
#include <stdio.h>


static LXValue fn_level_tag(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("level_tag");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "level_tag", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "level_tag", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = px_uninit();
    LXValue px_err_3_val = px_null();
    int px_err_3_proped = 0;
    px_srcpos("level_tag", 9);
    _v2 = ({ LXValue _t4 = _v1; LXValue _t5 = px_null(); if (px_is_truthy(px_eq(_t4, px_str("info")))) { _t5 = ({ LXValue _blk = px_null(); _blk = px_str("I"); _blk; }); } else if (px_is_truthy(px_eq(_t4, px_str("warn")))) { _t5 = ({ LXValue _blk = px_null(); _blk = px_str("W"); _blk; }); } else if (px_is_truthy(px_eq(_t4, px_str("error")))) { _t5 = ({ LXValue _blk = px_null(); _blk = px_str("E"); _blk; }); } else if (1) { _t5 = ({ LXValue _blk = px_null(); _blk = px_str("?"); _blk; }); } else { px_match_fail(_t4); } _t5; });
    px_srcpos("level_tag", 18);
    return _v2;
px_err_3:
    if (px_err_3_proped) return px_err_3_val;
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
    LXValue _v7 = px_uninit();
    LXValue _v8 = px_uninit();
    LXValue px_err_9_val = px_null();
    int px_err_9_proped = 0;
    px_srcpos("main", 31);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("info")}, 1));
    px_srcpos("main", 32);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("warn")}, 1));
    px_srcpos("main", 33);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("error")}, 1));
    px_srcpos("main", 34);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("eq: "), px_call(px_get_global("str"), (LXValue[]){px_eq(px_str("info"), px_str("info"))}, 1))}, 1));
    px_srcpos("main", 35);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("tag I: "), px_call(px_get_global("level_tag"), (LXValue[]){px_str("info")}, 1))}, 1));
    px_srcpos("main", 36);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("tag W: "), px_call(px_get_global("level_tag"), (LXValue[]){px_str("warn")}, 1))}, 1));
    px_srcpos("main", 37);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("tag E: "), px_call(px_get_global("level_tag"), (LXValue[]){px_str("error")}, 1))}, 1));
    px_srcpos("main", 38);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("tag ?: "), px_call(px_get_global("level_tag"), (LXValue[]){px_str("other")}, 1))}, 1));
    px_srcpos("main", 41);
    px_srcpos("main", 42);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("code A: "), px_call(px_get_global("str"), (LXValue[]){px_int(1LL)}, 1))}, 1));
    px_srcpos("main", 43);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("code B: "), px_call(px_get_global("str"), (LXValue[]){px_int(2LL)}, 1))}, 1));
    px_srcpos("main", 44);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("code OK: "), px_call(px_get_global("str"), (LXValue[]){px_bool(true)}, 1))}, 1));
    px_srcpos("main", 47);
    _v1 = px_enum_checked("Kind", "Str", 1);
    px_srcpos("main", 48);
    _v2 = ({ LXValue _t10 = _v1; LXValue _t11 = px_null(); if ((_t10.type == PX_ENUM && strcmp(_t10.as.obj->as.enum_inst.variant, "Int") == 0)) { _t11 = ({ LXValue _blk = px_null(); _blk = px_str("int"); _blk; }); } else if ((_t10.type == PX_ENUM && strcmp(_t10.as.obj->as.enum_inst.variant, "Str") == 0)) { _t11 = ({ LXValue _blk = px_null(); _blk = px_str("str"); _blk; }); } else { px_match_fail(_t10); } _t11; });
    px_srcpos("main", 53);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("kind: "), _v2)}, 1));
    px_srcpos("main", 56);
    _v3 = px_list_n((LXValue[]){}, 0);
    px_srcpos("main", 57);
    (void)(px_method(_v3, "append", (LXValue[]){px_int(1LL)}, 1));
    px_srcpos("main", 58);
    (void)(px_method(_v3, "append", (LXValue[]){px_int(2LL)}, 1));
    px_srcpos("main", 59);
    (void)(px_method(_v3, "append", (LXValue[]){px_int(3LL)}, 1));
    px_srcpos("main", 60);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("a: "), px_call(px_get_global("str"), (LXValue[]){_v3}, 1))}, 1));
    px_srcpos("main", 63);
    _v4 = px_list_n((LXValue[]){}, 0);
    px_srcpos("main", 64);
    (void)(px_method(_v4, "append", (LXValue[]){px_int(1LL)}, 1));
    px_srcpos("main", 65);
    (void)(px_method(_v4, "append", (LXValue[]){px_int(2LL)}, 1));
    px_srcpos("main", 66);
    (void)(px_method(_v4, "append", (LXValue[]){px_int(3LL)}, 1));
    px_srcpos("main", 67);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("b: "), px_call(px_get_global("str"), (LXValue[]){_v4}, 1))}, 1));
    px_srcpos("main", 68);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("append eq: "), px_call(px_get_global("str"), (LXValue[]){px_eq(_v3, _v4)}, 1))}, 1));
    px_srcpos("main", 71);
    _v5 = px_list_n((LXValue[]){px_list_n((LXValue[]){}, 0), px_list_n((LXValue[]){}, 0)}, 2);
    px_srcpos("main", 72);
    (void)(px_method(px_index(_v5, px_int(0LL)), "append", (LXValue[]){px_int(10LL)}, 1));
    px_srcpos("main", 73);
    (void)(px_method(px_index(_v5, px_int(1LL)), "append", (LXValue[]){px_int(20LL)}, 1));
    px_srcpos("main", 74);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("rows: "), px_call(px_get_global("str"), (LXValue[]){_v5}, 1))}, 1));
    px_srcpos("main", 75);
    _v6 = ({ LXValue _d = px_dict(); { LXValue _k = px_str("k"); LXValue _v = px_list_n((LXValue[]){}, 0); px_dict_set_checked(_d, _k, _v); } _d; });
    px_srcpos("main", 76);
    (void)(px_method(px_index(_v6, px_str("k")), "append", (LXValue[]){px_int(99LL)}, 1));
    px_srcpos("main", 77);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("m: "), px_call(px_get_global("str"), (LXValue[]){_v6}, 1))}, 1));
    px_srcpos("main", 80);
    _v7 = px_struct("Bag", (char*[]){"items"}, (LXValue[]){px_list_n((LXValue[]){}, 0)}, 1);
    px_srcpos("main", 81);
    (void)(px_method(px_field(_v7, "items"), "append", (LXValue[]){px_int(7LL)}, 1));
    px_srcpos("main", 82);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("bag: "), px_call(px_get_global("str"), (LXValue[]){px_field(_v7, "items")}, 1))}, 1));
    px_srcpos("main", 85);
    _v8 = px_int(5LL);
    px_srcpos("main", 86);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("cmp: "), px_call(px_get_global("str"), (LXValue[]){px_lt(_v8, px_neg(px_int(3LL)))}, 1))}, 1));
    px_srcpos("main", 87);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("cmp2: "), px_call(px_get_global("str"), (LXValue[]){px_lt(_v8, px_neg(px_int(1LL)))}, 1))}, 1));
    px_srcpos("main", 88);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("sugar ok")}, 1));
px_err_9:
    if (px_err_9_proped) return px_err_9_val;
    return px_null();
}

int main(int argc, char** argv) {
    px_args_init(argc, argv);
    px_register_builtins();
    px_set_global("level_tag", px_func("level_tag", fn_level_tag, NULL));
    px_set_global("main", px_func("main", fn_main, NULL));
    px_srcpos("<top>", 6);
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
