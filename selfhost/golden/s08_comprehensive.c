/* 由普贤 (PuXian) 编译器自动生成 — px build */
#include "runtime.h"
#include <string.h>
#include <stdio.h>

static LXValue fn_closure_1(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "<closure1>", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "<closure1>", 2, nargs);
    LXValue _v10 = (nargs > 0) ? args[0] : px_null();
    LXValue _v11 = (nargs > 1) ? args[1] : px_null();
    LXValue px_cerr_1_val = px_null();
    int px_cerr_1_proped = 0;
    return ({ LXValue _blk = px_null(); _blk = px_add(_v10, _v11); _blk; });
px_cerr_1:
    if (px_cerr_1_proped) return px_cerr_1_val;
    return px_null();
}
static LXValue fn_closure_2(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "<closure2>", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "<closure2>", 1, nargs);
    LXValue _v12 = (nargs > 0) ? args[0] : px_null();
    LXValue px_cerr_2_val = px_null();
    int px_cerr_2_proped = 0;
    return px_mul(_v12, _v12);
px_cerr_2:
    if (px_cerr_2_proped) return px_cerr_2_val;
    return px_null();
}
static LXValue fn_closure_3(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    LXValue _v13 = (nargs > 0) ? args[0] : px_null();
    LXValue px_cerr_3_val = px_null();
    int px_cerr_3_proped = 0;
    return px_mul(_v13, _v13);
px_cerr_3:
    if (px_cerr_3_proped) return px_cerr_3_val;
    return px_null();
}

static LXValue fn_Point_area(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("area");
    if (nargs > 0) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "area", 0, nargs);
    LXValue px_err_1_val = px_null();
    int px_err_1_proped = 0;
    px_srcpos("area", 20);
    return px_float(1.5);
px_err_1:
    if (px_err_1_proped) return px_err_1_val;
    return px_null();
}

static LXValue fn_each(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("each");
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "each", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "each", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = px_uninit();
    LXValue px_err_4_val = px_null();
    int px_err_4_proped = 0;
    px_srcpos("each", 10);
    LXValue _t5 = _v1;
    int _il1 = px_iter_prepare(_t5);
    for (int _t6 = 0; _t6 < _il1; _t6++) {
        px_iter_ck(_t5, _il1);
        _v3 = px_iter_at(_t5, px_int(_t6));
        px_srcpos("each", 11);
        (void)(px_call(_v2, (LXValue[]){_v3}, 1));
        px_iter_ck(_t5, _il1);
    }
px_err_4:
    if (px_err_4_proped) return px_err_4_val;
    return px_null();
}

static LXValue fn_unique(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("unique");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "unique", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "unique", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = px_uninit();
    LXValue _v3 = px_uninit();
    LXValue px_err_4_val = px_null();
    int px_err_4_proped = 0;
    px_srcpos("unique", 14);
     _v2 = px_list_n((LXValue[]){}, 0);
    px_srcpos("unique", 15);
    LXValue _t5 = _v1;
    int _il2 = px_iter_prepare(_t5);
    for (int _t6 = 0; _t6 < _il2; _t6++) {
        px_iter_ck(_t5, _il2);
        _v3 = px_iter_at(_t5, px_int(_t6));
        px_srcpos("unique", 16);
        if (px_is_truthy(px_not(px_call(px_get_global("contains"), (LXValue[]){_v2, _v3}, 2)))) {
            px_srcpos("unique", 17);
            (void)(px_method(_v2, "append", (LXValue[]){_v3}, 1));
        }
        px_iter_ck(_t5, _il2);
    }
    px_srcpos("unique", 18);
    return _v2;
px_err_4:
    if (px_err_4_proped) return px_err_4_val;
    return px_null();
}

static LXValue fn_flatten(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("flatten");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "flatten", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "flatten", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = px_uninit();
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue px_err_5_val = px_null();
    int px_err_5_proped = 0;
    px_srcpos("flatten", 21);
     _v2 = px_list_n((LXValue[]){}, 0);
    px_srcpos("flatten", 22);
    LXValue _t6 = _v1;
    int _il3 = px_iter_prepare(_t6);
    for (int _t7 = 0; _t7 < _il3; _t7++) {
        px_iter_ck(_t6, _il3);
        _v3 = px_iter_at(_t6, px_int(_t7));
        px_srcpos("flatten", 23);
        if (px_is_truthy(px_eq(px_call(px_get_global("type"), (LXValue[]){_v3}, 1), px_str("list")))) {
            px_srcpos("flatten", 24);
            LXValue _t8 = _v3;
            int _il4 = px_iter_prepare(_t8);
            for (int _t9 = 0; _t9 < _il4; _t9++) {
                px_iter_ck(_t8, _il4);
                _v4 = px_iter_at(_t8, px_int(_t9));
                px_srcpos("flatten", 25);
                (void)(px_method(_v2, "append", (LXValue[]){_v4}, 1));
                px_iter_ck(_t8, _il4);
            }
        }
        else {
            px_srcpos("flatten", 27);
            (void)(px_method(_v2, "append", (LXValue[]){_v3}, 1));
        }
        px_iter_ck(_t6, _il3);
    }
    px_srcpos("flatten", 28);
    return _v2;
px_err_5:
    if (px_err_5_proped) return px_err_5_val;
    return px_null();
}

static LXValue fn_zip_lists(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("zip_lists");
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "zip_lists", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "zip_lists", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue px_err_6_val = px_null();
    int px_err_6_proped = 0;
    px_srcpos("zip_lists", 31);
     _v3 = px_list_n((LXValue[]){}, 0);
    px_srcpos("zip_lists", 32);
     _v4 = ({ LXValue _s1 = px_call(px_get_global("len"), (LXValue[]){_v1}, 1); LXValue _s2 = px_call(px_get_global("len"), (LXValue[]){_v2}, 1); px_call(px_get_global("min"), (LXValue[]){_s1, _s2}, 2); });
    px_srcpos("zip_lists", 33);
    LXValue _t7 = px_call(px_get_global("range"), (LXValue[]){_v4}, 1);
    int _il5 = px_iter_prepare(_t7);
    for (int _t8 = 0; _t8 < _il5; _t8++) {
        px_iter_ck(_t7, _il5);
        _v5 = px_iter_at(_t7, px_int(_t8));
        px_srcpos("zip_lists", 34);
        (void)(px_method(_v3, "append", (LXValue[]){px_list_n((LXValue[]){px_index(_v1, _v5), px_index(_v2, _v5)}, 2)}, 1));
        px_iter_ck(_t7, _il5);
    }
    px_srcpos("zip_lists", 35);
    return _v3;
px_err_6:
    if (px_err_6_proped) return px_err_6_val;
    return px_null();
}

static LXValue fn_chunk(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("chunk");
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "chunk", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "chunk", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue _v7 = px_uninit();
    LXValue _v8 = px_uninit();
    LXValue px_err_9_val = px_null();
    int px_err_9_proped = 0;
    px_srcpos("chunk", 47);
    if (px_is_truthy(px_ne(px_call(px_get_global("type"), (LXValue[]){_v2}, 1), px_str("int")))) {
        px_srcpos("chunk", 48);
        (void)(px_call(px_get_global("panic"), (LXValue[]){px_add(px_str("chunk 的 n 需要 int，实际是 "), px_call(px_get_global("type"), (LXValue[]){_v2}, 1))}, 1));
    }
    px_srcpos("chunk", 49);
    if (px_is_truthy(px_le(_v2, px_int(0LL)))) {
        px_srcpos("chunk", 50);
        (void)(px_call(px_get_global("panic"), (LXValue[]){px_add(px_str("chunk 的 n 需要正整数，实际是 "), px_call(px_get_global("str"), (LXValue[]){_v2}, 1))}, 1));
    }
    px_srcpos("chunk", 51);
     _v3 = px_list_n((LXValue[]){}, 0);
    px_srcpos("chunk", 52);
    _v4 = px_call(px_get_global("len"), (LXValue[]){_v1}, 1);
    px_srcpos("chunk", 53);
    _v5 = px_int(0LL);
    px_srcpos("chunk", 54);
    while (px_is_truthy(px_lt(_v5, _v4))) {
        px_srcpos("chunk", 55);
        _v6 = _v2;
        px_srcpos("chunk", 56);
        if (px_is_truthy(px_gt(px_add(_v5, _v6), _v4))) {
            px_srcpos("chunk", 57);
             _v6 = px_sub(_v4, _v5);
        }
        px_srcpos("chunk", 58);
        _v7 = px_list_n((LXValue[]){}, 0);
        px_srcpos("chunk", 59);
        _v8 = px_int(0LL);
        px_srcpos("chunk", 60);
        while (px_is_truthy(px_lt(_v8, _v6))) {
            px_srcpos("chunk", 61);
            (void)(px_method(_v7, "append", (LXValue[]){px_index(_v1, px_add(_v5, _v8))}, 1));
            px_srcpos("chunk", 62);
             _v8 = px_add(_v8, px_int(1LL));
        }
        px_srcpos("chunk", 63);
         _v5 = px_add(_v5, _v6);
        px_srcpos("chunk", 64);
        (void)(px_method(_v3, "append", (LXValue[]){_v7}, 1));
    }
    px_srcpos("chunk", 65);
    return _v3;
px_err_9:
    if (px_err_9_proped) return px_err_9_val;
    return px_null();
}

static LXValue fn_group_by(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("group_by");
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "group_by", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "group_by", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue px_err_7_val = px_null();
    int px_err_7_proped = 0;
    px_srcpos("group_by", 69);
     _v3 = px_call(px_get_global("json_parse"), (LXValue[]){px_str("{}")}, 1);
    px_srcpos("group_by", 70);
    LXValue _t8 = _v1;
    int _il6 = px_iter_prepare(_t8);
    for (int _t9 = 0; _t9 < _il6; _t9++) {
        px_iter_ck(_t8, _il6);
        _v4 = px_iter_at(_t8, px_int(_t9));
        px_srcpos("group_by", 71);
         _v5 = px_call(px_get_global("str"), (LXValue[]){px_call(_v2, (LXValue[]){_v4}, 1)}, 1);
        px_srcpos("group_by", 72);
        if (px_is_truthy(px_method(_v3, "has", (LXValue[]){_v5}, 1))) {
            px_srcpos("group_by", 73);
            _v6 = px_index(_v3, _v5);
            px_srcpos("group_by", 74);
            (void)(px_method(_v6, "append", (LXValue[]){_v4}, 1));
            px_srcpos("group_by", 75);
            (void)(px_method(_v3, "set", (LXValue[]){_v5, _v6}, 2));
        }
        else {
            px_srcpos("group_by", 77);
            (void)(px_method(_v3, "set", (LXValue[]){_v5, px_list_n((LXValue[]){_v4}, 1)}, 2));
        }
        px_iter_ck(_t8, _il6);
    }
    px_srcpos("group_by", 78);
    return _v3;
px_err_7:
    if (px_err_7_proped) return px_err_7_val;
    return px_null();
}

static LXValue fn_sort_by(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("sort_by");
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "sort_by", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "sort_by", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue px_err_7_val = px_null();
    int px_err_7_proped = 0;
    px_srcpos("sort_by", 81);
     _v3 = px_list_n((LXValue[]){}, 0);
    px_srcpos("sort_by", 82);
    LXValue _t8 = _v1;
    int _il7 = px_iter_prepare(_t8);
    for (int _t9 = 0; _t9 < _il7; _t9++) {
        px_iter_ck(_t8, _il7);
        _v4 = px_iter_at(_t8, px_int(_t9));
        px_srcpos("sort_by", 83);
        (void)(px_method(_v3, "append", (LXValue[]){px_list_n((LXValue[]){px_call(_v2, (LXValue[]){_v4}, 1), _v4}, 2)}, 1));
        px_iter_ck(_t8, _il7);
    }
    px_srcpos("sort_by", 84);
     _v3 = px_call(px_get_global("sorted"), (LXValue[]){_v3}, 1);
    px_srcpos("sort_by", 85);
     _v5 = px_list_n((LXValue[]){}, 0);
    px_srcpos("sort_by", 86);
    LXValue _t10 = _v3;
    int _il8 = px_iter_prepare(_t10);
    for (int _t11 = 0; _t11 < _il8; _t11++) {
        px_iter_ck(_t10, _il8);
        _v6 = px_iter_at(_t10, px_int(_t11));
        px_srcpos("sort_by", 87);
        (void)(px_method(_v5, "append", (LXValue[]){px_index(_v6, px_int(1LL))}, 1));
        px_iter_ck(_t10, _il8);
    }
    px_srcpos("sort_by", 88);
    return _v5;
px_err_7:
    if (px_err_7_proped) return px_err_7_val;
    return px_null();
}

static LXValue fn_greet(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("greet");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "greet", 1, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "greet", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_int(2LL);
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue px_err_5_val = px_null();
    int px_err_5_proped = 0;
    px_srcpos("greet", 23);
    _v3 = px_add(px_add(px_str("hi "), px_call(px_get_global("str"), (LXValue[]){_v1}, 1)), px_str(""));
    px_srcpos("greet", 24);
    _v4 = px_int(0LL);
    px_srcpos("greet", 25);
    while (px_is_truthy(px_lt(_v4, _v2))) {
        px_srcpos("greet", 26);
         _v3 = px_add(_v3, px_str("!"));
        px_srcpos("greet", 27);
         _v4 = px_add(_v4, px_int(1LL));
    }
    px_srcpos("greet", 28);
    return _v3;
px_err_5:
    if (px_err_5_proped) return px_err_5_val;
    return px_null();
}

static LXValue fn_process(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("process");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "process", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "process", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = px_uninit();
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue _v7 = px_uninit();
    LXValue _v8 = px_uninit();
    LXValue _v9 = px_uninit();
    LXValue _v10 = px_uninit();
    LXValue px_err_11_val = px_null();
    int px_err_11_proped = 0;
    px_srcpos("process", 31);
    _v2 = ({ LXValue _t12 = px_list(0); LXValue _t13 = _v1; for (int _il9 = px_iter_prepare(_t13), _t15=0; _t15<_il9; _t15++) { px_iter_ck(_t13, _il9); LXValue _t14 = px_iter_at(_t13, px_int(_t15)); LXValue _cv16 = _t14; if (px_is_truthy(px_gt(px_chk_uninit(_cv16, "x"), px_int(0LL)))) { px_list_push(_t12, px_mul(px_chk_uninit(_cv16, "x"), px_int(2LL))); }  }  _t12; });
    px_srcpos("process", 32);
    _v3 = ({ LXValue _t17 = px_list(0); LXValue _t18 = px_call(px_get_global("range"), (LXValue[]){px_int(10LL)}, 1); for (int _il10 = px_iter_prepare(_t18), _t20=0; _t20<_il10; _t20++) { px_iter_ck(_t18, _il10); LXValue _t19 = px_iter_at(_t18, px_int(_t20)); LXValue _cv21 = _t19; if (px_is_truthy(({ LXValue _t22 = px_eq(px_mod(px_chk_uninit(_cv21, "x"), px_int(2LL)), px_int(1LL)); px_is_truthy(_t22) ? px_ne(px_chk_uninit(_cv21, "x"), px_int(5LL)) : _t22; }))) { px_list_push(_t17, px_chk_uninit(_cv21, "x")); }  }  _t17; });
    px_srcpos("process", 33);
    _v4 = ({ LXValue _t23 = px_dict(); LXValue _t24 = px_method(_v1, "items", (LXValue[]){}, 0); for (int _il11 = px_iter_prepare(_t24), _t26=0; _t26<_il11; _t26++) { px_iter_ck(_t24, _il11); LXValue _t25 = px_iter_at(_t24, px_int(_t26)); px_unpack_ck(_t25, 2); LXValue _cv27_0 = px_index(_t25, px_int(0)); LXValue _cv28_1 = px_index(_t25, px_int(1)); { LXValue _k = px_call(px_get_global("str"), (LXValue[]){px_chk_uninit(_cv27_0, "k")}, 1); LXValue _v = px_chk_uninit(_cv27_0, "k"); px_dict_set_checked(_t23, _k, _v); }  }  _t23; });
    px_srcpos("process", 34);
    _v5 = px_index(_v1, px_int(0LL));
    px_srcpos("process", 35);
    _v6 = px_index(_v1, px_neg(px_int(1LL)));
    px_srcpos("process", 36);
    _v7 = px_slice(_v1, px_int(1LL), px_int(3LL), px_null());
    px_srcpos("process", 37);
    _v8 = px_slice(_v1, px_null(), px_null(), px_null());
    px_srcpos("process", 38);
    _v9 = px_slice(_v1, px_null(), px_null(), px_neg(px_int(1LL)));
    px_srcpos("process", 39);
    _v10 = px_slice(_v1, px_null(), px_null(), px_int(2LL));
    px_srcpos("process", 40);
    return px_list_n((LXValue[]){_v2, _v3, _v4, _v5, _v6, _v7, _v8, _v9, _v10}, 9);
px_err_11:
    if (px_err_11_proped) return px_err_11_val;
    return px_null();
}

static LXValue fn_use_ops(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("use_ops");
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "use_ops", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "use_ops", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue _v7 = px_uninit();
    LXValue _v8 = px_uninit();
    LXValue px_err_9_val = px_null();
    int px_err_9_proped = 0;
    px_srcpos("use_ops", 43);
    _v3 = px_call(px_get_global("double"), (LXValue[]){_v1}, 1);
    px_srcpos("use_ops", 44);
    _v4 = ({ LXValue _t10 = _v1; px_is_null(_t10) ? px_int(42LL) : _t10; });
    px_srcpos("use_ops", 45);
    _v5 = ({ LXValue _t11 = _v1; px_is_null(_t11) ? px_null() : px_field(_t11, "name"); });
    px_srcpos("use_ops", 46);
    _v6 = ({ LXValue _t12 = _v1; if (px_is_result(_t12)) { if (!px_result_ok(_t12)) px_error("R1004: 强制解包 !: 值为 Err(%s)", px_to_string(px_result_unwrap(_t12))); _t12 = px_result_unwrap(_t12); } if (px_is_null(_t12)) px_error("R1004: 强制解包 !: 值为 null"); _t12; });
    px_srcpos("use_ops", 47);
    _v7 = px_field(px_field(({ LXValue _t13 = _v1; if (px_is_result(_t13)) { if (!px_result_ok(_t13)) px_error("R1004: 强制解包 !: 值为 Err(%s)", px_to_string(px_result_unwrap(_t13))); _t13 = px_result_unwrap(_t13); } if (px_is_null(_t13)) px_error("R1004: 强制解包 !: 值为 null"); _t13; }), "b"), "c");
    px_srcpos("use_ops", 48);
    _v8 = px_index(px_index(_v1, px_int(0LL)), px_int(1LL));
    px_srcpos("use_ops", 49);
    return px_add(px_add(px_add(px_add(px_add(_v3, _v4), px_call(px_get_global("len"), (LXValue[]){_v5}, 1)), _v6), _v7), _v8);
px_err_9:
    if (px_err_9_proped) return px_err_9_val;
    return px_null();
}

static LXValue fn_double(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("double");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "double", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "double", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue px_err_2_val = px_null();
    int px_err_2_proped = 0;
    px_srcpos("double", 52);
    return px_mul(_v1, px_int(2LL));
px_err_2:
    if (px_err_2_proped) return px_err_2_val;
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
    px_srcpos("main", 55);
    _v1 = px_list_n((LXValue[]){px_enum_checked("Shape", "Circle", 1), px_enum_checked("Shape", "Square", 1)}, 2);
    px_srcpos("main", 56);
    _v2 = px_struct("Point", (char*[]){"x", "y"}, (LXValue[]){px_int(3LL), px_int(4LL)}, 2);
    px_srcpos("main", 57);
    _v3 = ({ LXValue _t8 = px_index(_v1, px_int(0LL)); LXValue _t9 = px_null(); if ((_t8.type == PX_ENUM && strcmp(_t8.as.obj->as.enum_inst.variant, "Circle") == 0)) { _t9 = ({ LXValue _blk = px_null(); _blk = px_str("circle"); _blk; }); } else if ((_t8.type == PX_ENUM && strcmp(_t8.as.obj->as.enum_inst.variant, "Square") == 0)) { _t9 = ({ LXValue _blk = px_null(); _blk = px_str("square"); _blk; }); } else { px_match_fail(_t8); } _t9; });
    px_srcpos("main", 62);
    (void)(px_call(px_get_global("print"), (LXValue[]){_v3}, 1));
    px_srcpos("main", 63);
    (void)(px_call(px_get_global("print"), (LXValue[]){fn_Point_area((LXValue[]){_v2}, 1, NULL)}, 1));
    px_srcpos("main", 64);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_call(px_get_global("greet"), (LXValue[]){px_str("px")}, 1)}, 1));
    px_srcpos("main", 65);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_call(px_get_global("greet"), (LXValue[]){px_str("px"), px_int(3LL)}, 2)}, 1));
    px_srcpos("main", 66);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_call(px_get_global("process"), (LXValue[]){px_list_n((LXValue[]){px_int(1LL), px_neg(px_int(2LL)), px_int(3LL), px_int(4LL)}, 4)}, 1)}, 1));
    px_srcpos("main", 67);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_call(px_get_global("use_ops"), (LXValue[]){px_int(5LL), px_int(6LL)}, 2)}, 1));
    px_srcpos("main", 68);
    _v4 = px_func("<closure1>", fn_closure_1, NULL);
    px_srcpos("main", 69);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_call(_v4, (LXValue[]){px_int(1LL), px_int(2LL)}, 2)}, 1));
    px_srcpos("main", 70);
    _v5 = px_func("<closure2>", fn_closure_2, NULL);
    px_srcpos("main", 71);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_call(_v5, (LXValue[]){px_int(9LL)}, 1)}, 1));
    px_srcpos("main", 72);
    _v6 = px_gen_lazy(px_call(px_get_global("range"), (LXValue[]){px_int(4LL)}, 1), px_func("<closure3>", fn_closure_3, NULL), px_null());
    px_srcpos("main", 73);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_call(px_get_global("list"), (LXValue[]){_v6}, 1)}, 1));
    px_srcpos("main", 74);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_int(31LL)}, 1));
    px_srcpos("main", 75);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_int(10LL)}, 1));
    px_srcpos("main", 76);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_float(250)}, 1));
    px_srcpos("main", 77);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_neg(px_int(7LL))}, 1));
    px_srcpos("main", 78);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_not(px_bool(true))}, 1));
    px_srcpos("main", 79);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_idiv(px_int(5LL), px_int(2LL))}, 1));
    px_srcpos("main", 80);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_pow(px_int(2LL), px_int(8LL))}, 1));
    px_srcpos("main", 81);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_shl(px_int(1LL), px_int(4LL))}, 1));
    px_srcpos("main", 82);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_shr(px_int(255LL), px_int(2LL))}, 1));
px_err_7:
    if (px_err_7_proped) return px_err_7_val;
    return px_null();
}

int main(int argc, char** argv) {
    px_args_init(argc, argv);
    px_register_builtins();
    px_set_global("each", px_func("each", fn_each, NULL));
    px_set_global("unique", px_func("unique", fn_unique, NULL));
    px_set_global("flatten", px_func("flatten", fn_flatten, NULL));
    px_set_global("zip_lists", px_func("zip_lists", fn_zip_lists, NULL));
    px_set_global("chunk", px_func("chunk", fn_chunk, NULL));
    px_set_global("group_by", px_func("group_by", fn_group_by, NULL));
    px_set_global("sort_by", px_func("sort_by", fn_sort_by, NULL));
    px_set_global("greet", px_func("greet", fn_greet, NULL));
    px_set_global("process", px_func("process", fn_process, NULL));
    px_set_global("use_ops", px_func("use_ops", fn_use_ops, NULL));
    px_set_global("double", px_func("double", fn_double, NULL));
    px_set_global("main", px_func("main", fn_main, NULL));
    px_set_global("Point.area", px_func("Point.area", fn_Point_area, NULL));
    px_srcpos("<top>", 5);
    px_set_global("MAX_N", px_int(100LL));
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
