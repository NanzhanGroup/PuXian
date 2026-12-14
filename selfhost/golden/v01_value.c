/* 由普贤 (PuXian) 编译器自动生成 — px build */
#include "runtime.h"
#include <string.h>
#include <stdio.h>

static LXValue fn_closure_1(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    LXValue _v9 = (nargs > 0) ? args[0] : px_null();
    LXValue px_cerr_1_val = px_null();
    int px_cerr_1_proped = 0;
    return _v9;
px_cerr_1:
    if (px_cerr_1_proped) return px_cerr_1_val;
    return px_null();
}
static LXValue fn_closure_2(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "<closure2>", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "<closure2>", 1, nargs);
    LXValue _v10 = (nargs > 0) ? args[0] : px_null();
    LXValue px_cerr_2_val = px_null();
    int px_cerr_2_proped = 0;
    return ({ LXValue _blk = px_null(); _blk = px_mul(_v10, px_int(2LL)); _blk; });
px_cerr_2:
    if (px_cerr_2_proped) return px_cerr_2_val;
    return px_null();
}

static LXValue fn_v_type(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_type");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_type", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_type", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue px_err_2_val = px_null();
    int px_err_2_proped = 0;
    px_srcpos("v_type", 22);
    return px_call(px_get_global("type"), (LXValue[]){_v1}, 1);
px_err_2:
    if (px_err_2_proped) return px_err_2_val;
    return px_null();
}

static LXValue fn_v_str(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_str");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_str", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_str", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = px_uninit();
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue _v7 = px_uninit();
    LXValue px_err_8_val = px_null();
    int px_err_8_proped = 0;
    px_srcpos("v_str", 31);
    _v2 = px_call(px_get_global("type"), (LXValue[]){_v1}, 1);
    px_srcpos("v_str", 32);
    if (px_is_truthy(px_eq(_v2, px_str("list")))) {
        px_srcpos("v_str", 33);
        _v3 = px_list_n((LXValue[]){}, 0);
        px_srcpos("v_str", 34);
        LXValue _t9 = _v1;
        int _il1 = px_iter_prepare(_t9);
        for (int _t10 = 0; _t10 < _il1; _t10++) {
            px_iter_ck(_t9, _il1);
            _v4 = px_iter_at(_t9, px_int(_t10));
            px_srcpos("v_str", 35);
            (void)(px_method(_v3, "append", (LXValue[]){px_call(px_get_global("v_str"), (LXValue[]){_v4}, 1)}, 1));
            px_iter_ck(_t9, _il1);
        }
        px_srcpos("v_str", 36);
        return px_add(px_add(px_str("["), px_call(px_get_global("join"), (LXValue[]){px_str(", "), _v3}, 2)), px_str("]"));
    }
    else if (px_is_truthy(px_eq(_v2, px_str("tuple")))) {
        px_srcpos("v_str", 38);
        _v3 = px_list_n((LXValue[]){}, 0);
        px_srcpos("v_str", 39);
        LXValue _t11 = _v1;
        int _il2 = px_iter_prepare(_t11);
        for (int _t12 = 0; _t12 < _il2; _t12++) {
            px_iter_ck(_t11, _il2);
            _v4 = px_iter_at(_t11, px_int(_t12));
            px_srcpos("v_str", 40);
            (void)(px_method(_v3, "append", (LXValue[]){px_call(px_get_global("v_str"), (LXValue[]){_v4}, 1)}, 1));
            px_iter_ck(_t11, _il2);
        }
        px_srcpos("v_str", 41);
        return px_add(px_add(px_str("("), px_call(px_get_global("join"), (LXValue[]){px_str(", "), _v3}, 2)), px_str(")"));
    }
    else if (px_is_truthy(px_eq(_v2, px_str("dict")))) {
        px_srcpos("v_str", 43);
        _v3 = px_list_n((LXValue[]){}, 0);
        px_srcpos("v_str", 44);
        _v5 = px_method(_v1, "keys", (LXValue[]){}, 0);
        px_srcpos("v_str", 45);
        LXValue _t13 = _v5;
        int _il3 = px_iter_prepare(_t13);
        for (int _t14 = 0; _t14 < _il3; _t14++) {
            px_iter_ck(_t13, _il3);
            _v6 = px_iter_at(_t13, px_int(_t14));
            px_srcpos("v_str", 46);
            (void)(px_method(_v3, "append", (LXValue[]){px_add(px_add(_v6, px_str(": ")), px_call(px_get_global("v_str"), (LXValue[]){px_index(_v1, _v6)}, 1))}, 1));
            px_iter_ck(_t13, _il3);
        }
        px_srcpos("v_str", 47);
        _v7 = px_call(px_get_global("sorted"), (LXValue[]){_v3}, 1);
        px_srcpos("v_str", 48);
        return px_add(px_add(px_str("{"), px_call(px_get_global("join"), (LXValue[]){px_str(", "), _v7}, 2)), px_str("}"));
    }
    else {
        px_srcpos("v_str", 50);
        return px_call(px_get_global("str"), (LXValue[]){_v1}, 1);
    }
px_err_8:
    if (px_err_8_proped) return px_err_8_val;
    return px_null();
}

static LXValue fn_v_eq(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_eq");
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_eq", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_eq", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue _v7 = px_uninit();
    LXValue px_err_8_val = px_null();
    int px_err_8_proped = 0;
    px_srcpos("v_eq", 54);
    _v3 = px_call(px_get_global("type"), (LXValue[]){_v1}, 1);
    px_srcpos("v_eq", 55);
    _v4 = px_call(px_get_global("type"), (LXValue[]){_v2}, 1);
    px_srcpos("v_eq", 56);
    if (px_is_truthy(({ LXValue _t9 = px_eq(_v3, px_str("int")); px_is_truthy(_t9) ? px_eq(_v4, px_str("int")) : _t9; }))) {
        px_srcpos("v_eq", 57);
        return px_eq(_v1, _v2);
    }
    px_srcpos("v_eq", 58);
    if (px_is_truthy(({ LXValue _t10 = px_eq(_v3, px_str("int")); px_is_truthy(_t10) ? px_eq(_v4, px_str("float")) : _t10; }))) {
        px_srcpos("v_eq", 59);
        return px_eq(px_call(px_get_global("float"), (LXValue[]){_v1}, 1), _v2);
    }
    px_srcpos("v_eq", 60);
    if (px_is_truthy(({ LXValue _t11 = px_eq(_v3, px_str("float")); px_is_truthy(_t11) ? px_eq(_v4, px_str("int")) : _t11; }))) {
        px_srcpos("v_eq", 61);
        return px_eq(_v1, px_call(px_get_global("float"), (LXValue[]){_v2}, 1));
    }
    px_srcpos("v_eq", 62);
    if (px_is_truthy(({ LXValue _t12 = px_eq(_v3, px_str("float")); px_is_truthy(_t12) ? px_eq(_v4, px_str("float")) : _t12; }))) {
        px_srcpos("v_eq", 63);
        return px_eq(_v1, _v2);
    }
    px_srcpos("v_eq", 64);
    if (px_is_truthy(({ LXValue _t13 = px_eq(_v3, px_str("string")); px_is_truthy(_t13) ? px_eq(_v4, px_str("string")) : _t13; }))) {
        px_srcpos("v_eq", 65);
        return px_eq(_v1, _v2);
    }
    px_srcpos("v_eq", 66);
    if (px_is_truthy(({ LXValue _t14 = px_eq(_v3, px_str("bool")); px_is_truthy(_t14) ? px_eq(_v4, px_str("bool")) : _t14; }))) {
        px_srcpos("v_eq", 67);
        return px_eq(_v1, _v2);
    }
    px_srcpos("v_eq", 68);
    if (px_is_truthy(({ LXValue _t15 = px_eq(_v3, px_str("null")); px_is_truthy(_t15) ? px_eq(_v4, px_str("null")) : _t15; }))) {
        px_srcpos("v_eq", 69);
        return px_bool(true);
    }
    px_srcpos("v_eq", 70);
    if (px_is_truthy(({ LXValue _t16 = px_eq(_v3, px_str("list")); px_is_truthy(_t16) ? px_eq(_v4, px_str("list")) : _t16; }))) {
        px_srcpos("v_eq", 71);
        if (px_is_truthy(({ LXValue _s1 = px_call(px_get_global("len"), (LXValue[]){_v1}, 1); LXValue _s2 = px_call(px_get_global("len"), (LXValue[]){_v2}, 1); px_ne(_s1, _s2); }))) {
            px_srcpos("v_eq", 72);
            return px_bool(false);
        }
        px_srcpos("v_eq", 73);
        LXValue _t17 = px_call(px_get_global("range"), (LXValue[]){px_call(px_get_global("len"), (LXValue[]){_v1}, 1)}, 1);
        int _il4 = px_iter_prepare(_t17);
        for (int _t18 = 0; _t18 < _il4; _t18++) {
            px_iter_ck(_t17, _il4);
            _v5 = px_iter_at(_t17, px_int(_t18));
            px_srcpos("v_eq", 74);
            if (px_is_truthy(px_not(px_call(px_get_global("v_eq"), (LXValue[]){px_index(_v1, _v5), px_index(_v2, _v5)}, 2)))) {
                px_srcpos("v_eq", 75);
                return px_bool(false);
            }
            px_iter_ck(_t17, _il4);
        }
        px_srcpos("v_eq", 76);
        return px_bool(true);
    }
    px_srcpos("v_eq", 77);
    if (px_is_truthy(({ LXValue _t19 = px_eq(_v3, px_str("tuple")); px_is_truthy(_t19) ? px_eq(_v4, px_str("tuple")) : _t19; }))) {
        px_srcpos("v_eq", 78);
        if (px_is_truthy(({ LXValue _s3 = px_call(px_get_global("len"), (LXValue[]){_v1}, 1); LXValue _s4 = px_call(px_get_global("len"), (LXValue[]){_v2}, 1); px_ne(_s3, _s4); }))) {
            px_srcpos("v_eq", 79);
            return px_bool(false);
        }
        px_srcpos("v_eq", 80);
        LXValue _t20 = px_call(px_get_global("range"), (LXValue[]){px_call(px_get_global("len"), (LXValue[]){_v1}, 1)}, 1);
        int _il5 = px_iter_prepare(_t20);
        for (int _t21 = 0; _t21 < _il5; _t21++) {
            px_iter_ck(_t20, _il5);
            _v5 = px_iter_at(_t20, px_int(_t21));
            px_srcpos("v_eq", 81);
            if (px_is_truthy(px_not(px_call(px_get_global("v_eq"), (LXValue[]){px_index(_v1, _v5), px_index(_v2, _v5)}, 2)))) {
                px_srcpos("v_eq", 82);
                return px_bool(false);
            }
            px_iter_ck(_t20, _il5);
        }
        px_srcpos("v_eq", 83);
        return px_bool(true);
    }
    px_srcpos("v_eq", 84);
    if (px_is_truthy(({ LXValue _t22 = px_eq(_v3, px_str("dict")); px_is_truthy(_t22) ? px_eq(_v4, px_str("dict")) : _t22; }))) {
        px_srcpos("v_eq", 85);
        _v6 = px_method(_v1, "keys", (LXValue[]){}, 0);
        px_srcpos("v_eq", 86);
        if (px_is_truthy(({ LXValue _s5 = px_call(px_get_global("len"), (LXValue[]){_v6}, 1); LXValue _s6 = px_call(px_get_global("len"), (LXValue[]){px_method(_v2, "keys", (LXValue[]){}, 0)}, 1); px_ne(_s5, _s6); }))) {
            px_srcpos("v_eq", 87);
            return px_bool(false);
        }
        px_srcpos("v_eq", 88);
        LXValue _t23 = _v6;
        int _il6 = px_iter_prepare(_t23);
        for (int _t24 = 0; _t24 < _il6; _t24++) {
            px_iter_ck(_t23, _il6);
            _v7 = px_iter_at(_t23, px_int(_t24));
            px_srcpos("v_eq", 89);
            if (px_is_truthy(px_not(px_method(_v2, "has", (LXValue[]){_v7}, 1)))) {
                px_srcpos("v_eq", 90);
                return px_bool(false);
            }
            px_srcpos("v_eq", 91);
            if (px_is_truthy(px_not(px_call(px_get_global("v_eq"), (LXValue[]){px_index(_v1, _v7), px_index(_v2, _v7)}, 2)))) {
                px_srcpos("v_eq", 92);
                return px_bool(false);
            }
            px_iter_ck(_t23, _il6);
        }
        px_srcpos("v_eq", 93);
        return px_bool(true);
    }
    px_srcpos("v_eq", 95);
    return px_eq(_v1, _v2);
px_err_8:
    if (px_err_8_proped) return px_err_8_val;
    return px_null();
}

static LXValue fn_v_cmp(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_cmp");
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_cmp", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_cmp", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue px_err_7_val = px_null();
    int px_err_7_proped = 0;
    px_srcpos("v_cmp", 99);
    _v3 = px_call(px_get_global("type"), (LXValue[]){_v1}, 1);
    px_srcpos("v_cmp", 100);
    _v4 = px_call(px_get_global("type"), (LXValue[]){_v2}, 1);
    px_srcpos("v_cmp", 101);
    if (px_is_truthy(({ LXValue _t8 = px_eq(_v3, px_str("int")); px_is_truthy(_t8) ? px_eq(_v4, px_str("int")) : _t8; }))) {
        px_srcpos("v_cmp", 102);
        if (px_is_truthy(px_lt(_v1, _v2))) {
            px_srcpos("v_cmp", 103);
            return px_neg(px_int(1LL));
        }
        px_srcpos("v_cmp", 104);
        if (px_is_truthy(px_gt(_v1, _v2))) {
            px_srcpos("v_cmp", 105);
            return px_int(1LL);
        }
        px_srcpos("v_cmp", 106);
        return px_int(0LL);
    }
    px_srcpos("v_cmp", 108);
    if (px_is_truthy(({ LXValue _t11 = ({ LXValue _t9 = px_eq(_v3, px_str("int")); px_is_truthy(_t9) ? _t9 : px_eq(_v3, px_str("float")); }); px_is_truthy(_t11) ? ({ LXValue _t10 = px_eq(_v4, px_str("int")); px_is_truthy(_t10) ? _t10 : px_eq(_v4, px_str("float")); }) : _t11; }))) {
        px_srcpos("v_cmp", 109);
        _v5 = _v1;
        px_srcpos("v_cmp", 110);
        _v6 = _v2;
        px_srcpos("v_cmp", 111);
        if (px_is_truthy(px_eq(_v3, px_str("int")))) {
            px_srcpos("v_cmp", 112);
             _v5 = px_call(px_get_global("float"), (LXValue[]){_v1}, 1);
        }
        px_srcpos("v_cmp", 113);
        if (px_is_truthy(px_eq(_v4, px_str("int")))) {
            px_srcpos("v_cmp", 114);
             _v6 = px_call(px_get_global("float"), (LXValue[]){_v2}, 1);
        }
        px_srcpos("v_cmp", 115);
        if (px_is_truthy(px_lt(_v5, _v6))) {
            px_srcpos("v_cmp", 116);
            return px_neg(px_int(1LL));
        }
        px_srcpos("v_cmp", 117);
        if (px_is_truthy(px_gt(_v5, _v6))) {
            px_srcpos("v_cmp", 118);
            return px_int(1LL);
        }
        px_srcpos("v_cmp", 119);
        return px_int(0LL);
    }
    px_srcpos("v_cmp", 120);
    if (px_is_truthy(({ LXValue _t12 = px_eq(_v3, px_str("string")); px_is_truthy(_t12) ? px_eq(_v4, px_str("string")) : _t12; }))) {
        px_srcpos("v_cmp", 121);
        if (px_is_truthy(px_lt(_v1, _v2))) {
            px_srcpos("v_cmp", 122);
            return px_neg(px_int(1LL));
        }
        px_srcpos("v_cmp", 123);
        if (px_is_truthy(px_gt(_v1, _v2))) {
            px_srcpos("v_cmp", 124);
            return px_int(1LL);
        }
        px_srcpos("v_cmp", 125);
        return px_int(0LL);
    }
    px_srcpos("v_cmp", 126);
    return px_null();
px_err_7:
    if (px_err_7_proped) return px_err_7_val;
    return px_null();
}

static LXValue fn_v_arith(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_arith");
    if (nargs < 3) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_arith", 3, nargs);
    if (nargs > 3) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_arith", 3, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue _v7 = px_uninit();
    LXValue px_err_8_val = px_null();
    int px_err_8_proped = 0;
    px_srcpos("v_arith", 130);
    _v4 = px_call(px_get_global("type"), (LXValue[]){_v2}, 1);
    px_srcpos("v_arith", 131);
    _v5 = px_call(px_get_global("type"), (LXValue[]){_v3}, 1);
    px_srcpos("v_arith", 132);
    if (px_is_truthy(px_eq(_v1, px_str("+")))) {
        px_srcpos("v_arith", 134);
        if (px_is_truthy(({ LXValue _t9 = px_eq(_v4, px_str("int")); px_is_truthy(_t9) ? px_eq(_v5, px_str("int")) : _t9; }))) {
            px_srcpos("v_arith", 135);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_add(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_arith", 136);
        if (px_is_truthy(({ LXValue _t10 = px_eq(_v4, px_str("int")); px_is_truthy(_t10) ? px_eq(_v5, px_str("float")) : _t10; }))) {
            px_srcpos("v_arith", 137);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_add(px_call(px_get_global("float"), (LXValue[]){_v2}, 1), _v3); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_arith", 138);
        if (px_is_truthy(({ LXValue _t11 = px_eq(_v4, px_str("float")); px_is_truthy(_t11) ? px_eq(_v5, px_str("int")) : _t11; }))) {
            px_srcpos("v_arith", 139);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_add(_v2, px_call(px_get_global("float"), (LXValue[]){_v3}, 1)); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_arith", 140);
        if (px_is_truthy(({ LXValue _t12 = px_eq(_v4, px_str("float")); px_is_truthy(_t12) ? px_eq(_v5, px_str("float")) : _t12; }))) {
            px_srcpos("v_arith", 141);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_add(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_arith", 142);
        if (px_is_truthy(({ LXValue _t13 = px_eq(_v4, px_str("string")); px_is_truthy(_t13) ? px_eq(_v5, px_str("string")) : _t13; }))) {
            px_srcpos("v_arith", 143);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_add(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_arith", 147);
        if (px_is_truthy(({ LXValue _t14 = px_eq(_v4, px_str("bytes")); px_is_truthy(_t14) ? px_eq(_v5, px_str("bytes")) : _t14; }))) {
            px_srcpos("v_arith", 148);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_call(px_get_global("bytes_concat"), (LXValue[]){_v2, _v3}, 2); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_arith", 149);
        if (px_is_truthy(({ LXValue _t15 = px_eq(_v4, px_str("list")); px_is_truthy(_t15) ? px_eq(_v5, px_str("list")) : _t15; }))) {
            px_srcpos("v_arith", 150);
            _v6 = px_list_n((LXValue[]){}, 0);
            px_srcpos("v_arith", 151);
            LXValue _t16 = _v2;
            int _il7 = px_iter_prepare(_t16);
            for (int _t17 = 0; _t17 < _il7; _t17++) {
                px_iter_ck(_t16, _il7);
                _v7 = px_iter_at(_t16, px_int(_t17));
                px_srcpos("v_arith", 152);
                (void)(px_method(_v6, "append", (LXValue[]){_v7}, 1));
                px_iter_ck(_t16, _il7);
            }
            px_srcpos("v_arith", 153);
            LXValue _t18 = _v3;
            int _il8 = px_iter_prepare(_t18);
            for (int _t19 = 0; _t19 < _il8; _t19++) {
                px_iter_ck(_t18, _il8);
                _v7 = px_iter_at(_t18, px_int(_t19));
                px_srcpos("v_arith", 154);
                (void)(px_method(_v6, "append", (LXValue[]){_v7}, 1));
                px_iter_ck(_t18, _il8);
            }
            px_srcpos("v_arith", 155);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = _v6; px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_arith", 156);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_add(px_add(px_add(px_str("无法相加: "), _v4), px_str(" + ")), _v5); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_arith", 158);
    if (px_is_truthy(({ LXValue _t21 = ({ LXValue _t20 = px_eq(_v1, px_str("*")); px_is_truthy(_t20) ? px_eq(_v4, px_str("string")) : _t20; }); px_is_truthy(_t21) ? px_eq(_v5, px_str("int")) : _t21; }))) {
        px_srcpos("v_arith", 159);
        if (px_is_truthy(px_le(_v3, px_int(0LL)))) {
            px_srcpos("v_arith", 160);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_str(""); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_arith", 161);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_mul(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_arith", 162);
    if (px_is_truthy(({ LXValue _t22 = px_eq(_v4, px_str("int")); px_is_truthy(_t22) ? px_eq(_v5, px_str("int")) : _t22; }))) {
        px_srcpos("v_arith", 163);
        return px_call(px_get_global("v_int_op"), (LXValue[]){_v1, _v2, _v3}, 3);
    }
    px_srcpos("v_arith", 165);
    return px_call(px_get_global("v_float_op"), (LXValue[]){_v1, _v2, _v3}, 3);
px_err_8:
    if (px_err_8_proped) return px_err_8_val;
    return px_null();
}

static LXValue fn_v_int_op(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_int_op");
    if (nargs < 3) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_int_op", 3, nargs);
    if (nargs > 3) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_int_op", 3, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue px_err_4_val = px_null();
    int px_err_4_proped = 0;
    px_srcpos("v_int_op", 168);
    if (px_is_truthy(px_eq(_v1, px_str("-")))) {
        px_srcpos("v_int_op", 169);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_sub(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_int_op", 170);
    if (px_is_truthy(px_eq(_v1, px_str("*")))) {
        px_srcpos("v_int_op", 171);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_mul(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_int_op", 172);
    if (px_is_truthy(px_eq(_v1, px_str("/")))) {
        px_srcpos("v_int_op", 174);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_div(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_int_op", 175);
    if (px_is_truthy(px_eq(_v1, px_str("//")))) {
        px_srcpos("v_int_op", 176);
        if (px_is_truthy(px_eq(_v3, px_int(0LL)))) {
            px_srcpos("v_int_op", 177);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_str("除零错误"); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_int_op", 178);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_idiv(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_int_op", 179);
    if (px_is_truthy(px_eq(_v1, px_str("%")))) {
        px_srcpos("v_int_op", 180);
        if (px_is_truthy(px_eq(_v3, px_int(0LL)))) {
            px_srcpos("v_int_op", 181);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_str("除零错误"); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_int_op", 182);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_mod(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_int_op", 183);
    if (px_is_truthy(px_eq(_v1, px_str("**")))) {
        px_srcpos("v_int_op", 185);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_pow(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_int_op", 186);
    if (px_is_truthy(px_eq(_v1, px_str("<<")))) {
        px_srcpos("v_int_op", 187);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_shl(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_int_op", 188);
    if (px_is_truthy(px_eq(_v1, px_str(">>")))) {
        px_srcpos("v_int_op", 189);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_shr(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_int_op", 190);
    if (px_is_truthy(px_eq(_v1, px_str(">>>")))) {
        px_srcpos("v_int_op", 191);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_ushr(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_int_op", 192);
    if (px_is_truthy(px_eq(_v1, px_str("&")))) {
        px_srcpos("v_int_op", 193);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_bitand(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_int_op", 194);
    if (px_is_truthy(px_eq(_v1, px_str("|")))) {
        px_srcpos("v_int_op", 195);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_bitor(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_int_op", 196);
    if (px_is_truthy(px_eq(_v1, px_str("^")))) {
        px_srcpos("v_int_op", 197);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_bitxor(_v2, _v3); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_int_op", 198);
    return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_add(px_str("未知运算符 "), _v1); px_dict_set_checked(_d, _k, _v); } _d; });
px_err_4:
    if (px_err_4_proped) return px_err_4_val;
    return px_null();
}

static LXValue fn_v_opname(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_opname");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_opname", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_opname", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue px_err_2_val = px_null();
    int px_err_2_proped = 0;
    px_srcpos("v_opname", 201);
    if (px_is_truthy(px_eq(_v1, px_str("-")))) {
        px_srcpos("v_opname", 202);
        return px_str("相减");
    }
    px_srcpos("v_opname", 203);
    if (px_is_truthy(px_eq(_v1, px_str("*")))) {
        px_srcpos("v_opname", 204);
        return px_str("相乘");
    }
    px_srcpos("v_opname", 205);
    if (px_is_truthy(px_eq(_v1, px_str("/")))) {
        px_srcpos("v_opname", 206);
        return px_str("相除");
    }
    px_srcpos("v_opname", 207);
    if (px_is_truthy(px_eq(_v1, px_str("//")))) {
        px_srcpos("v_opname", 208);
        return px_str("整除");
    }
    px_srcpos("v_opname", 209);
    if (px_is_truthy(px_eq(_v1, px_str("%")))) {
        px_srcpos("v_opname", 210);
        return px_str("取模");
    }
    px_srcpos("v_opname", 211);
    if (px_is_truthy(px_eq(_v1, px_str("**")))) {
        px_srcpos("v_opname", 212);
        return px_str("幂运算");
    }
    px_srcpos("v_opname", 213);
    return px_str("运算");
px_err_2:
    if (px_err_2_proped) return px_err_2_val;
    return px_null();
}

static LXValue fn_v_bitname(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_bitname");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_bitname", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_bitname", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue px_err_2_val = px_null();
    int px_err_2_proped = 0;
    px_srcpos("v_bitname", 215);
    if (px_is_truthy(px_eq(_v1, px_str("&")))) {
        px_srcpos("v_bitname", 216);
        return px_str("按位与");
    }
    px_srcpos("v_bitname", 217);
    if (px_is_truthy(px_eq(_v1, px_str("|")))) {
        px_srcpos("v_bitname", 218);
        return px_str("按位或");
    }
    px_srcpos("v_bitname", 219);
    if (px_is_truthy(px_eq(_v1, px_str("^")))) {
        px_srcpos("v_bitname", 220);
        return px_str("按位异或");
    }
    px_srcpos("v_bitname", 221);
    if (px_is_truthy(px_eq(_v1, px_str("<<")))) {
        px_srcpos("v_bitname", 222);
        return px_str("左移");
    }
    px_srcpos("v_bitname", 223);
    if (px_is_truthy(px_eq(_v1, px_str(">>")))) {
        px_srcpos("v_bitname", 224);
        return px_str("右移");
    }
    px_srcpos("v_bitname", 225);
    if (px_is_truthy(px_eq(_v1, px_str(">>>")))) {
        px_srcpos("v_bitname", 226);
        return px_str("无符号右移");
    }
    px_srcpos("v_bitname", 227);
    return px_str("按位运算");
px_err_2:
    if (px_err_2_proped) return px_err_2_val;
    return px_null();
}

static LXValue fn_v_is_bit(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_is_bit");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_is_bit", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_is_bit", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue px_err_2_val = px_null();
    int px_err_2_proped = 0;
    px_srcpos("v_is_bit", 229);
    return ({ LXValue _t7 = ({ LXValue _t6 = ({ LXValue _t5 = ({ LXValue _t4 = ({ LXValue _t3 = px_eq(_v1, px_str("&")); px_is_truthy(_t3) ? _t3 : px_eq(_v1, px_str("|")); }); px_is_truthy(_t4) ? _t4 : px_eq(_v1, px_str("^")); }); px_is_truthy(_t5) ? _t5 : px_eq(_v1, px_str("<<")); }); px_is_truthy(_t6) ? _t6 : px_eq(_v1, px_str(">>")); }); px_is_truthy(_t7) ? _t7 : px_eq(_v1, px_str(">>>")); });
px_err_2:
    if (px_err_2_proped) return px_err_2_val;
    return px_null();
}

static LXValue fn_v_float_op(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_float_op");
    if (nargs < 3) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_float_op", 3, nargs);
    if (nargs > 3) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_float_op", 3, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue _v7 = px_uninit();
    LXValue px_err_8_val = px_null();
    int px_err_8_proped = 0;
    px_srcpos("v_float_op", 232);
    _v4 = px_call(px_get_global("type"), (LXValue[]){_v2}, 1);
    px_srcpos("v_float_op", 233);
    _v5 = px_call(px_get_global("type"), (LXValue[]){_v3}, 1);
    px_srcpos("v_float_op", 234);
    if (px_is_truthy(({ LXValue _t9 = px_ne(_v4, px_str("int")); px_is_truthy(_t9) ? px_ne(_v4, px_str("float")) : _t9; }))) {
        px_srcpos("v_float_op", 235);
        if (px_is_truthy(px_call(px_get_global("v_is_bit"), (LXValue[]){_v1}, 1))) {
            px_srcpos("v_float_op", 236);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_add(px_add(px_call(px_get_global("v_bitname"), (LXValue[]){_v1}, 1), px_str(" 需要整数，实际是 ")), _v4); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_float_op", 237);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_add(px_add(px_add(px_add(px_add(px_add(px_add(px_str("无法"), px_call(px_get_global("v_opname"), (LXValue[]){_v1}, 1)), px_str(": ")), _v4), px_str(" ")), _v1), px_str(" ")), _v5); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_float_op", 238);
    if (px_is_truthy(({ LXValue _t10 = px_ne(_v5, px_str("int")); px_is_truthy(_t10) ? px_ne(_v5, px_str("float")) : _t10; }))) {
        px_srcpos("v_float_op", 239);
        if (px_is_truthy(px_call(px_get_global("v_is_bit"), (LXValue[]){_v1}, 1))) {
            px_srcpos("v_float_op", 240);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_add(px_add(px_call(px_get_global("v_bitname"), (LXValue[]){_v1}, 1), px_str(" 需要整数，实际是 ")), _v5); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_float_op", 241);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_add(px_add(px_add(px_add(px_add(px_add(px_add(px_str("无法"), px_call(px_get_global("v_opname"), (LXValue[]){_v1}, 1)), px_str(": ")), _v4), px_str(" ")), _v1), px_str(" ")), _v5); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_float_op", 242);
    _v6 = _v2;
    px_srcpos("v_float_op", 243);
    _v7 = _v3;
    px_srcpos("v_float_op", 244);
    if (px_is_truthy(px_eq(_v4, px_str("int")))) {
        px_srcpos("v_float_op", 245);
         _v6 = px_call(px_get_global("float"), (LXValue[]){_v2}, 1);
    }
    px_srcpos("v_float_op", 246);
    if (px_is_truthy(px_eq(_v5, px_str("int")))) {
        px_srcpos("v_float_op", 247);
         _v7 = px_call(px_get_global("float"), (LXValue[]){_v3}, 1);
    }
    px_srcpos("v_float_op", 248);
    if (px_is_truthy(px_eq(_v1, px_str("-")))) {
        px_srcpos("v_float_op", 249);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_sub(_v6, _v7); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_float_op", 250);
    if (px_is_truthy(px_eq(_v1, px_str("*")))) {
        px_srcpos("v_float_op", 251);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_mul(_v6, _v7); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_float_op", 252);
    if (px_is_truthy(px_eq(_v1, px_str("/")))) {
        px_srcpos("v_float_op", 254);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_div(_v6, _v7); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_float_op", 255);
    if (px_is_truthy(px_eq(_v1, px_str("//")))) {
        px_srcpos("v_float_op", 256);
        if (px_is_truthy(px_eq(_v7, px_float(0)))) {
            px_srcpos("v_float_op", 257);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_str("除零错误"); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_float_op", 258);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_idiv(_v6, _v7); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_float_op", 259);
    if (px_is_truthy(px_eq(_v1, px_str("%")))) {
        px_srcpos("v_float_op", 260);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_mod(_v6, _v7); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_float_op", 261);
    if (px_is_truthy(px_eq(_v1, px_str("**")))) {
        px_srcpos("v_float_op", 262);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("v"); LXValue _v = px_pow(_v6, _v7); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_float_op", 264);
    if (px_is_truthy(px_call(px_get_global("v_is_bit"), (LXValue[]){_v1}, 1))) {
        px_srcpos("v_float_op", 265);
        if (px_is_truthy(px_ne(_v4, px_str("int")))) {
            px_srcpos("v_float_op", 266);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_add(px_add(px_call(px_get_global("v_bitname"), (LXValue[]){_v1}, 1), px_str(" 需要整数，实际是 ")), _v4); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("v_float_op", 267);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_add(px_add(px_call(px_get_global("v_bitname"), (LXValue[]){_v1}, 1), px_str(" 需要整数，实际是 ")), _v5); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("v_float_op", 268);
    return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_add(px_str("未知运算符 "), _v1); px_dict_set_checked(_d, _k, _v); } _d; });
px_err_8:
    if (px_err_8_proped) return px_err_8_val;
    return px_null();
}

static LXValue fn_v_truthy(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_truthy");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_truthy", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_truthy", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = px_uninit();
    LXValue px_err_3_val = px_null();
    int px_err_3_proped = 0;
    px_srcpos("v_truthy", 272);
    _v2 = px_call(px_get_global("type"), (LXValue[]){_v1}, 1);
    px_srcpos("v_truthy", 273);
    if (px_is_truthy(px_eq(_v2, px_str("null")))) {
        px_srcpos("v_truthy", 274);
        return px_bool(false);
    }
    px_srcpos("v_truthy", 275);
    if (px_is_truthy(px_eq(_v2, px_str("bool")))) {
        px_srcpos("v_truthy", 276);
        return _v1;
    }
    px_srcpos("v_truthy", 277);
    if (px_is_truthy(px_eq(_v2, px_str("int")))) {
        px_srcpos("v_truthy", 278);
        return px_ne(_v1, px_int(0LL));
    }
    px_srcpos("v_truthy", 279);
    if (px_is_truthy(px_eq(_v2, px_str("float")))) {
        px_srcpos("v_truthy", 280);
        return px_ne(_v1, px_float(0));
    }
    px_srcpos("v_truthy", 281);
    if (px_is_truthy(px_eq(_v2, px_str("string")))) {
        px_srcpos("v_truthy", 282);
        return px_gt(px_call(px_get_global("len"), (LXValue[]){_v1}, 1), px_int(0LL));
    }
    px_srcpos("v_truthy", 283);
    if (px_is_truthy(px_eq(_v2, px_str("list")))) {
        px_srcpos("v_truthy", 284);
        return px_gt(px_call(px_get_global("len"), (LXValue[]){_v1}, 1), px_int(0LL));
    }
    px_srcpos("v_truthy", 285);
    if (px_is_truthy(px_eq(_v2, px_str("dict")))) {
        px_srcpos("v_truthy", 286);
        return px_gt(px_call(px_get_global("len"), (LXValue[]){_v1}, 1), px_int(0LL));
    }
    px_srcpos("v_truthy", 287);
    return px_bool(true);
px_err_3:
    if (px_err_3_proped) return px_err_3_val;
    return px_null();
}

static LXValue fn_v_int(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_int");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_int", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_int", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue px_err_2_val = px_null();
    int px_err_2_proped = 0;
    px_srcpos("v_int", 290);
    return px_call(px_get_global("int"), (LXValue[]){_v1}, 1);
px_err_2:
    if (px_err_2_proped) return px_err_2_val;
    return px_null();
}

static LXValue fn_v_float(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("v_float");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "v_float", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "v_float", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue px_err_2_val = px_null();
    int px_err_2_proped = 0;
    px_srcpos("v_float", 292);
    return px_call(px_get_global("float"), (LXValue[]){_v1}, 1);
px_err_2:
    if (px_err_2_proped) return px_err_2_val;
    return px_null();
}

static LXValue fn_check(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("check");
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "check", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "check", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue px_err_3_val = px_null();
    int px_err_3_proped = 0;
    px_srcpos("check", 14);
    if (px_is_truthy(_v2)) {
        px_srcpos("check", 15);
        px_set_global("g_pass", px_add(px_get_global("g_pass"), px_int(1LL)));
        px_srcpos("check", 16);
        (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("[PASS] "), _v1)}, 1));
    }
    else {
        px_srcpos("check", 18);
        px_set_global("g_fail", px_add(px_get_global("g_fail"), px_int(1LL)));
        px_srcpos("check", 19);
        (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("[FAIL] "), _v1)}, 1));
    }
px_err_3:
    if (px_err_3_proped) return px_err_3_val;
    return px_null();
}

static LXValue fn_check_value(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("check_value");
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "check_value", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "check_value", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue px_err_3_val = px_null();
    int px_err_3_proped = 0;
    px_srcpos("check_value", 23);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" v_type")), ({ LXValue _s7 = px_call(px_get_global("v_type"), (LXValue[]){_v2}, 1); LXValue _s8 = px_call(px_get_global("type"), (LXValue[]){_v2}, 1); px_eq(_s7, _s8); })}, 2));
    px_srcpos("check_value", 24);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" v_str")), ({ LXValue _s9 = px_call(px_get_global("v_str"), (LXValue[]){_v2}, 1); LXValue _s10 = px_call(px_get_global("str"), (LXValue[]){_v2}, 1); px_eq(_s9, _s10); })}, 2));
px_err_3:
    if (px_err_3_proped) return px_err_3_val;
    return px_null();
}

static LXValue fn_check_eq(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("check_eq");
    if (nargs < 4) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "check_eq", 4, nargs);
    if (nargs > 4) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "check_eq", 4, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue _v4 = (nargs > 3) ? args[3] : px_null();
    LXValue px_err_5_val = px_null();
    int px_err_5_proped = 0;
    px_srcpos("check_eq", 101);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" v_eq")), px_eq(px_call(px_get_global("v_eq"), (LXValue[]){_v2, _v3}, 2), _v4)}, 2));
    px_srcpos("check_eq", 102);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" 内置")), px_eq(px_eq(_v2, _v3), _v4)}, 2));
px_err_5:
    if (px_err_5_proped) return px_err_5_val;
    return px_null();
}

static LXValue fn_check_cmp(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("check_cmp");
    if (nargs < 4) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "check_cmp", 4, nargs);
    if (nargs > 4) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "check_cmp", 4, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue _v4 = (nargs > 3) ? args[3] : px_null();
    LXValue _v5 = px_uninit();
    LXValue px_err_6_val = px_null();
    int px_err_6_proped = 0;
    px_srcpos("check_cmp", 130);
    _v5 = px_call(px_get_global("v_cmp"), (LXValue[]){_v2, _v3}, 2);
    px_srcpos("check_cmp", 131);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" v_cmp")), px_eq(_v5, _v4)}, 2));
    px_srcpos("check_cmp", 133);
    if (px_is_truthy(px_eq(_v4, px_neg(px_int(1LL))))) {
        px_srcpos("check_cmp", 134);
        (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" 内置<")), ({ LXValue _t7 = px_eq(px_lt(_v2, _v3), px_bool(true)); px_is_truthy(_t7) ? px_eq(px_gt(_v2, _v3), px_bool(false)) : _t7; })}, 2));
    }
    else if (px_is_truthy(px_eq(_v4, px_int(1LL)))) {
        px_srcpos("check_cmp", 136);
        (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" 内置>")), ({ LXValue _t8 = px_eq(px_gt(_v2, _v3), px_bool(true)); px_is_truthy(_t8) ? px_eq(px_lt(_v2, _v3), px_bool(false)) : _t8; })}, 2));
    }
    else {
        px_srcpos("check_cmp", 138);
        (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" 内置==")), ({ LXValue _t9 = px_eq(px_lt(_v2, _v3), px_bool(false)); px_is_truthy(_t9) ? px_eq(px_gt(_v2, _v3), px_bool(false)) : _t9; })}, 2));
    }
px_err_6:
    if (px_err_6_proped) return px_err_6_val;
    return px_null();
}

static LXValue fn_check_arith(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("check_arith");
    if (nargs < 5) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "check_arith", 5, nargs);
    if (nargs > 5) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "check_arith", 5, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue _v4 = (nargs > 3) ? args[3] : px_null();
    LXValue _v5 = (nargs > 4) ? args[4] : px_null();
    LXValue _v6 = px_uninit();
    LXValue px_err_7_val = px_null();
    int px_err_7_proped = 0;
    px_srcpos("check_arith", 160);
    _v6 = px_call(px_get_global("v_arith"), (LXValue[]){_v2, _v3, _v4}, 3);
    px_srcpos("check_arith", 161);
    if (px_is_truthy(px_index(_v6, px_str("ok")))) {
        px_srcpos("check_arith", 162);
        (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" v_arith")), px_eq(px_index(_v6, px_str("v")), _v5)}, 2));
        px_srcpos("check_arith", 163);
        (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" str")), ({ LXValue _s11 = px_call(px_get_global("str"), (LXValue[]){px_index(_v6, px_str("v"))}, 1); LXValue _s12 = px_call(px_get_global("str"), (LXValue[]){_v5}, 1); px_eq(_s11, _s12); })}, 2));
    }
    else {
        px_srcpos("check_arith", 165);
        (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" v_arith 错误")), px_bool(false)}, 2));
    }
px_err_7:
    if (px_err_7_proped) return px_err_7_val;
    return px_null();
}

static LXValue fn_check_arith_err(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("check_arith_err");
    if (nargs < 4) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "check_arith_err", 4, nargs);
    if (nargs > 4) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "check_arith_err", 4, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue _v4 = (nargs > 3) ? args[3] : px_null();
    LXValue _v5 = px_uninit();
    LXValue px_err_6_val = px_null();
    int px_err_6_proped = 0;
    px_srcpos("check_arith_err", 203);
    _v5 = px_call(px_get_global("v_arith"), (LXValue[]){_v2, _v3, _v4}, 3);
    px_srcpos("check_arith_err", 204);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" 报错")), px_not(px_index(_v5, px_str("ok")))}, 2));
px_err_6:
    if (px_err_6_proped) return px_err_6_val;
    return px_null();
}

static LXValue fn_check_truthy(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("check_truthy");
    if (nargs < 3) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "check_truthy", 3, nargs);
    if (nargs > 3) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "check_truthy", 3, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue px_err_4_val = px_null();
    int px_err_4_proped = 0;
    px_srcpos("check_truthy", 242);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" v_truthy")), px_eq(px_call(px_get_global("v_truthy"), (LXValue[]){_v2}, 1), _v3)}, 2));
    px_srcpos("check_truthy", 243);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_add(_v1, px_str(" 内置bool")), px_eq(px_call(px_get_global("bool"), (LXValue[]){_v2}, 1), _v3)}, 2));
px_err_4:
    if (px_err_4_proped) return px_err_4_val;
    return px_null();
}

int main(int argc, char** argv) {
    px_args_init(argc, argv);
    px_register_builtins();
    px_set_global("v_type", px_func("v_type", fn_v_type, NULL));
    px_set_global("v_str", px_func("v_str", fn_v_str, NULL));
    px_set_global("v_eq", px_func("v_eq", fn_v_eq, NULL));
    px_set_global("v_cmp", px_func("v_cmp", fn_v_cmp, NULL));
    px_set_global("v_arith", px_func("v_arith", fn_v_arith, NULL));
    px_set_global("v_int_op", px_func("v_int_op", fn_v_int_op, NULL));
    px_set_global("v_opname", px_func("v_opname", fn_v_opname, NULL));
    px_set_global("v_bitname", px_func("v_bitname", fn_v_bitname, NULL));
    px_set_global("v_is_bit", px_func("v_is_bit", fn_v_is_bit, NULL));
    px_set_global("v_float_op", px_func("v_float_op", fn_v_float_op, NULL));
    px_set_global("v_truthy", px_func("v_truthy", fn_v_truthy, NULL));
    px_set_global("v_int", px_func("v_int", fn_v_int, NULL));
    px_set_global("v_float", px_func("v_float", fn_v_float, NULL));
    px_set_global("check", px_func("check", fn_check, NULL));
    px_set_global("check_value", px_func("check_value", fn_check_value, NULL));
    px_set_global("check_eq", px_func("check_eq", fn_check_eq, NULL));
    px_set_global("check_cmp", px_func("check_cmp", fn_check_cmp, NULL));
    px_set_global("check_arith", px_func("check_arith", fn_check_arith, NULL));
    px_set_global("check_arith_err", px_func("check_arith_err", fn_check_arith_err, NULL));
    px_set_global("check_truthy", px_func("check_truthy", fn_check_truthy, NULL));
    px_srcpos("<top>", 10);
    px_set_global("g_pass", px_int(0LL));
    px_srcpos("<top>", 11);
    px_set_global("g_fail", px_int(0LL));
    px_srcpos("<top>", 27);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("== v_type / v_str 原子类型 ==")}, 1));
    px_srcpos("<top>", 28);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("int"), px_int(42LL)}, 2));
    px_srcpos("<top>", 29);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("neg int"), px_neg(px_int(7LL))}, 2));
    px_srcpos("<top>", 30);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("float 整"), px_float(3)}, 2));
    px_srcpos("<top>", 31);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("float 小"), px_float(3.14)}, 2));
    px_srcpos("<top>", 32);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("float 大"), px_float(1000000000000000)}, 2));
    px_srcpos("<top>", 33);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("float 超大"), px_float(10000000000000000)}, 2));
    px_srcpos("<top>", 34);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("float 负"), px_neg(px_float(2.5))}, 2));
    px_srcpos("<top>", 35);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("float 0.5"), px_float(0.5)}, 2));
    px_srcpos("<top>", 36);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("float sci"), px_float(15000000000)}, 2));
    px_srcpos("<top>", 38);
    px_set_global("bigv", px_float(10000000000000000));
    px_srcpos("<top>", 39);
    px_set_global("f_inf", px_get_global("bigv"));
    px_srcpos("<top>", 40);
    LXValue _t5 = px_call(px_get_global("range"), (LXValue[]){px_int(40LL)}, 1);
    int _il9 = px_iter_prepare(_t5);
    for (int _t6 = 0; _t6 < _il9; _t6++) {
        px_iter_ck(_t5, _il9);
        px_set_global("i", px_iter_at(_t5, px_int(_t6)));
        px_srcpos("<top>", 41);
        px_set_global("f_inf", px_mul(px_get_global("f_inf"), px_get_global("bigv")));
        px_iter_ck(_t5, _il9);
    }
    px_srcpos("<top>", 42);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("float inf"), px_get_global("f_inf")}, 2));
    px_srcpos("<top>", 43);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("float -inf"), px_sub(px_int(0LL), px_get_global("f_inf"))}, 2));
    px_srcpos("<top>", 44);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("float 0.0"), px_float(0)}, 2));
    px_srcpos("<top>", 45);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("float -0.0"), px_neg(px_float(0))}, 2));
    px_srcpos("<top>", 46);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("float tiny"), px_float(0.0000000001)}, 2));
    px_srcpos("<top>", 47);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("str"), px_str("hello")}, 2));
    px_srcpos("<top>", 48);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("str 中文"), px_str("普贤px")}, 2));
    px_srcpos("<top>", 49);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("str 转义"), px_str("a\"b\\c\nd\te")}, 2));
    px_srcpos("<top>", 50);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("bool true"), px_bool(true)}, 2));
    px_srcpos("<top>", 51);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("bool false"), px_bool(false)}, 2));
    px_srcpos("<top>", 52);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("null"), px_null()}, 2));
    px_srcpos("<top>", 53);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("int max"), px_int(9223372036854775807LL)}, 2));
    px_srcpos("<top>", 56);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("== v_str 容器 ==")}, 1));
    px_srcpos("<top>", 57);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("list"), px_list_n((LXValue[]){px_int(1LL), px_float(2.5), px_str("a"), px_bool(true), px_null()}, 5)}, 2));
    px_srcpos("<top>", 58);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("list 空"), px_list_n((LXValue[]){}, 0)}, 2));
    px_srcpos("<top>", 59);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("list 嵌套"), px_list_n((LXValue[]){px_int(1LL), px_list_n((LXValue[]){px_int(2LL), px_int(3LL)}, 2), ({ LXValue _d = px_dict(); { LXValue _k = px_str("k"); LXValue _v = px_list_n((LXValue[]){px_int(4LL), px_int(5LL)}, 2); px_dict_set_checked(_d, _k, _v); } _d; })}, 3)}, 2));
    px_srcpos("<top>", 60);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("list 字符串元素"), px_list_n((LXValue[]){px_str("a\"b"), px_str("x\ny")}, 2)}, 2));
    px_srcpos("<top>", 61);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("tuple"), px_tuple((LXValue[]){px_int(1LL), px_str("x")}, 2)}, 2));
    px_srcpos("<top>", 62);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("tuple 单元素"), px_tuple((LXValue[]){px_int(1LL)}, 1)}, 2));
    px_srcpos("<top>", 63);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("tuple 空"), px_tuple((LXValue[]){}, 0)}, 2));
    px_srcpos("<top>", 64);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("dict"), ({ LXValue _d = px_dict(); { LXValue _k = px_str("b"); LXValue _v = px_int(2LL); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("a"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } _d; })}, 2));
    px_srcpos("<top>", 65);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("dict 键排序边界"), ({ LXValue _d = px_dict(); { LXValue _k = px_str("a"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("a1"); LXValue _v = px_int(2LL); px_dict_set_checked(_d, _k, _v); } _d; })}, 2));
    px_srcpos("<top>", 66);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("dict 键排序2"), ({ LXValue _d = px_dict(); { LXValue _k = px_str("ab"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("a"); LXValue _v = px_int(2LL); px_dict_set_checked(_d, _k, _v); } _d; })}, 2));
    px_srcpos("<top>", 67);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("dict 嵌套"), ({ LXValue _d = px_dict(); { LXValue _k = px_str("a"); LXValue _v = ({ LXValue _d = px_dict(); { LXValue _k = px_str("b"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } _d; }); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("c"); LXValue _v = px_list_n((LXValue[]){px_int(1LL), px_int(2LL)}, 2); px_dict_set_checked(_d, _k, _v); } _d; })}, 2));
    px_srcpos("<top>", 68);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("dict 多键"), ({ LXValue _d = px_dict(); { LXValue _k = px_str("z"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("y"); LXValue _v = px_int(2LL); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("a"); LXValue _v = px_int(3LL); px_dict_set_checked(_d, _k, _v); } _d; })}, 2));
    px_srcpos("<top>", 70);
    px_set_global("ed", ({ LXValue _d = px_dict(); { LXValue _k = px_str("_"); LXValue _v = px_int(0LL); px_dict_set_checked(_d, _k, _v); } _d; }));
    px_srcpos("<top>", 71);
    (void)(px_method(px_get_global("ed"), "remove", (LXValue[]){px_str("_")}, 1));
    px_srcpos("<top>", 72);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("dict 空"), px_get_global("ed")}, 2));
    px_srcpos("<top>", 73);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("range"), px_call(px_get_global("range"), (LXValue[]){px_int(1LL), px_int(5LL), px_int(2LL)}, 3)}, 2));
    px_srcpos("<top>", 74);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("range 默认"), px_call(px_get_global("range"), (LXValue[]){px_int(3LL)}, 1)}, 2));
    px_srcpos("<top>", 75);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("gen"), px_gen_lazy(px_list_n((LXValue[]){px_int(1LL), px_int(2LL), px_int(3LL)}, 3), px_func("<closure1>", fn_closure_1, NULL), px_null())}, 2));
    px_srcpos("<top>", 76);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("闭包 fn"), px_func("<closure2>", fn_closure_2, NULL)}, 2));
    px_srcpos("<top>", 77);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("builtin"), px_get_global("print")}, 2));
    px_srcpos("<top>", 80);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("== v_type 对象类型 ==")}, 1));
    px_srcpos("<top>", 88);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("enum 值"), px_enum_checked("Color", "Red", 1)}, 2));
    px_srcpos("<top>", 89);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("enum type"), px_enum_checked("Color", "Green", 1)}, 2));
    px_srcpos("<top>", 90);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("struct 实例"), px_struct("Point", (char*[]){"x", "y"}, (LXValue[]){px_int(1LL), px_int(2LL)}, 2)}, 2));
    px_srcpos("<top>", 91);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("struct type"), px_struct("Point", (char*[]){"x", "y"}, (LXValue[]){px_int(3LL), px_int(4LL)}, 2)}, 2));
    px_srcpos("<top>", 94);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("result Ok"), px_call(px_get_global("Ok"), (LXValue[]){px_int(42LL)}, 1)}, 2));
    px_srcpos("<top>", 95);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("result Err"), px_call(px_get_global("Err"), (LXValue[]){px_str("bad")}, 1)}, 2));
    px_srcpos("<top>", 96);
    (void)(px_call(px_get_global("check_value"), (LXValue[]){px_str("result 嵌套"), px_call(px_get_global("Ok"), (LXValue[]){px_list_n((LXValue[]){px_int(1LL), px_int(2LL)}, 2)}, 1)}, 2));
    px_srcpos("<top>", 99);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("== v_eq 相等矩阵 ==")}, 1));
    px_srcpos("<top>", 104);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("int==int"), px_int(1LL), px_int(1LL), px_bool(true)}, 4));
    px_srcpos("<top>", 105);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("int!=int"), px_int(1LL), px_int(2LL), px_bool(false)}, 4));
    px_srcpos("<top>", 106);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("int==float"), px_int(1LL), px_float(1), px_bool(true)}, 4));
    px_srcpos("<top>", 107);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("int!=float"), px_int(1LL), px_float(1.5), px_bool(false)}, 4));
    px_srcpos("<top>", 108);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("float==float"), px_float(2.5), px_float(2.5), px_bool(true)}, 4));
    px_srcpos("<top>", 109);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("str==str"), px_str("a"), px_str("a"), px_bool(true)}, 4));
    px_srcpos("<top>", 110);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("null==null"), px_null(), px_null(), px_bool(true)}, 4));
    px_srcpos("<top>", 111);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("bool==bool"), px_bool(true), px_bool(true), px_bool(true)}, 4));
    px_srcpos("<top>", 112);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("bool!=int"), px_bool(true), px_int(1LL), px_bool(false)}, 4));
    px_srcpos("<top>", 113);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("list==list"), px_list_n((LXValue[]){px_int(1LL), px_int(2LL)}, 2), px_list_n((LXValue[]){px_int(1LL), px_int(2LL)}, 2), px_bool(true)}, 4));
    px_srcpos("<top>", 114);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("list!=list"), px_list_n((LXValue[]){px_int(1LL)}, 1), px_list_n((LXValue[]){px_int(2LL)}, 1), px_bool(false)}, 4));
    px_srcpos("<top>", 115);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("list 嵌套"), px_list_n((LXValue[]){px_int(1LL), px_list_n((LXValue[]){px_int(2LL)}, 1)}, 2), px_list_n((LXValue[]){px_int(1LL), px_list_n((LXValue[]){px_int(2LL)}, 1)}, 2), px_bool(true)}, 4));
    px_srcpos("<top>", 116);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("list 嵌套不等"), px_list_n((LXValue[]){px_int(1LL), px_list_n((LXValue[]){px_int(2LL)}, 1)}, 2), px_list_n((LXValue[]){px_int(1LL), px_list_n((LXValue[]){px_int(3LL)}, 1)}, 2), px_bool(false)}, 4));
    px_srcpos("<top>", 117);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("dict==dict"), ({ LXValue _d = px_dict(); { LXValue _k = px_str("a"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } _d; }), ({ LXValue _d = px_dict(); { LXValue _k = px_str("a"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } _d; }), px_bool(true)}, 4));
    px_srcpos("<top>", 118);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("dict!=dict"), ({ LXValue _d = px_dict(); { LXValue _k = px_str("a"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } _d; }), ({ LXValue _d = px_dict(); { LXValue _k = px_str("a"); LXValue _v = px_int(2LL); px_dict_set_checked(_d, _k, _v); } _d; }), px_bool(false)}, 4));
    px_srcpos("<top>", 119);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("dict 键序无关"), ({ LXValue _d = px_dict(); { LXValue _k = px_str("a"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("b"); LXValue _v = px_int(2LL); px_dict_set_checked(_d, _k, _v); } _d; }), ({ LXValue _d = px_dict(); { LXValue _k = px_str("b"); LXValue _v = px_int(2LL); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("a"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } _d; }), px_bool(true)}, 4));
    px_srcpos("<top>", 120);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("enum==enum"), px_enum_checked("Color", "Red", 1), px_enum_checked("Color", "Red", 1), px_bool(true)}, 4));
    px_srcpos("<top>", 121);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("enum!=enum"), px_enum_checked("Color", "Red", 1), px_enum_checked("Color", "Blue", 1), px_bool(false)}, 4));
    px_srcpos("<top>", 122);
    (void)(({ LXValue _s13 = px_call(px_get_global("Ok"), (LXValue[]){px_int(1LL)}, 1); LXValue _s14 = px_call(px_get_global("Ok"), (LXValue[]){px_int(1LL)}, 1); px_call(px_get_global("check_eq"), (LXValue[]){px_str("Ok==Ok"), _s13, _s14, px_bool(true)}, 4); }));
    px_srcpos("<top>", 123);
    (void)(({ LXValue _s15 = px_call(px_get_global("Ok"), (LXValue[]){px_int(1LL)}, 1); LXValue _s16 = px_call(px_get_global("Err"), (LXValue[]){px_int(1LL)}, 1); px_call(px_get_global("check_eq"), (LXValue[]){px_str("Ok!=Err"), _s15, _s16, px_bool(false)}, 4); }));
    px_srcpos("<top>", 124);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("tuple==tuple"), px_tuple((LXValue[]){px_int(1LL), px_int(2LL)}, 2), px_tuple((LXValue[]){px_int(1LL), px_int(2LL)}, 2), px_bool(true)}, 4));
    px_srcpos("<top>", 125);
    (void)(px_call(px_get_global("check_eq"), (LXValue[]){px_str("str!=int"), px_str("1"), px_int(1LL), px_bool(false)}, 4));
    px_srcpos("<top>", 128);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("== v_cmp 顺序比较 ==")}, 1));
    px_srcpos("<top>", 140);
    (void)(px_call(px_get_global("check_cmp"), (LXValue[]){px_str("int<int"), px_int(1LL), px_int(2LL), px_neg(px_int(1LL))}, 4));
    px_srcpos("<top>", 141);
    (void)(px_call(px_get_global("check_cmp"), (LXValue[]){px_str("int>int"), px_int(3LL), px_int(2LL), px_int(1LL)}, 4));
    px_srcpos("<top>", 142);
    (void)(px_call(px_get_global("check_cmp"), (LXValue[]){px_str("int==int"), px_int(5LL), px_int(5LL), px_int(0LL)}, 4));
    px_srcpos("<top>", 143);
    (void)(px_call(px_get_global("check_cmp"), (LXValue[]){px_str("int<float"), px_int(1LL), px_float(1.5), px_neg(px_int(1LL))}, 4));
    px_srcpos("<top>", 144);
    (void)(px_call(px_get_global("check_cmp"), (LXValue[]){px_str("float<int"), px_float(2.5), px_int(2LL), px_int(1LL)}, 4));
    px_srcpos("<top>", 145);
    (void)(px_call(px_get_global("check_cmp"), (LXValue[]){px_str("float<float"), px_float(1), px_float(1), px_int(0LL)}, 4));
    px_srcpos("<top>", 146);
    (void)(px_call(px_get_global("check_cmp"), (LXValue[]){px_str("str<str"), px_str("abc"), px_str("abd"), px_neg(px_int(1LL))}, 4));
    px_srcpos("<top>", 147);
    (void)(px_call(px_get_global("check_cmp"), (LXValue[]){px_str("str>str"), px_str("z"), px_str("a"), px_int(1LL)}, 4));
    px_srcpos("<top>", 148);
    (void)(px_call(px_get_global("check_cmp"), (LXValue[]){px_str("负数"), px_neg(px_int(3LL)), px_neg(px_int(2LL)), px_neg(px_int(1LL))}, 4));
    px_srcpos("<top>", 149);
    (void)(px_call(px_get_global("check_cmp"), (LXValue[]){px_str("负float"), px_neg(px_float(1.5)), px_neg(px_float(1)), px_neg(px_int(1LL))}, 4));
    px_srcpos("<top>", 152);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("list cmp 不支持"), px_eq(px_call(px_get_global("v_cmp"), (LXValue[]){px_list_n((LXValue[]){px_int(1LL)}, 1), px_list_n((LXValue[]){px_int(2LL)}, 1)}, 2), px_null())}, 2));
    px_srcpos("<top>", 153);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("dict cmp 不支持"), px_eq(px_call(px_get_global("v_cmp"), (LXValue[]){({ LXValue _d = px_dict(); { LXValue _k = px_str("a"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } _d; }), ({ LXValue _d = px_dict(); { LXValue _k = px_str("a"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } _d; })}, 2), px_null())}, 2));
    px_srcpos("<top>", 154);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("bool cmp 不支持"), px_eq(px_call(px_get_global("v_cmp"), (LXValue[]){px_bool(true), px_bool(false)}, 2), px_null())}, 2));
    px_srcpos("<top>", 155);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("null cmp 不支持"), px_eq(px_call(px_get_global("v_cmp"), (LXValue[]){px_null(), px_null()}, 2), px_null())}, 2));
    px_srcpos("<top>", 158);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("== v_arith 算术 ==")}, 1));
    px_srcpos("<top>", 167);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("int+int"), px_str("+"), px_int(7LL), px_int(2LL), px_int(9LL)}, 5));
    px_srcpos("<top>", 168);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("int+float"), px_str("+"), px_int(1LL), px_float(2.5), px_float(3.5)}, 5));
    px_srcpos("<top>", 169);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("float+float"), px_str("+"), px_float(1.5), px_float(2.5), px_float(4)}, 5));
    px_srcpos("<top>", 170);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("str+str"), px_str("+"), px_str("a"), px_str("b"), px_str("ab")}, 5));
    px_srcpos("<top>", 171);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("list+list"), px_str("+"), px_list_n((LXValue[]){px_int(1LL), px_int(2LL)}, 2), px_list_n((LXValue[]){px_int(3LL)}, 1), px_list_n((LXValue[]){px_int(1LL), px_int(2LL), px_int(3LL)}, 3)}, 5));
    px_srcpos("<top>", 172);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("int-int"), px_str("-"), px_int(7LL), px_int(2LL), px_int(5LL)}, 5));
    px_srcpos("<top>", 173);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("int*int"), px_str("*"), px_int(7LL), px_int(2LL), px_int(14LL)}, 5));
    px_srcpos("<top>", 174);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("int/int"), px_str("/"), px_int(7LL), px_int(2LL), px_float(3.5)}, 5));
    px_srcpos("<top>", 175);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("int//int"), px_str("//"), px_int(7LL), px_int(2LL), px_int(3LL)}, 5));
    px_srcpos("<top>", 176);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("neg//"), px_str("//"), px_neg(px_int(7LL)), px_int(2LL), px_neg(px_int(4LL))}, 5));
    px_srcpos("<top>", 177);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("neg//2"), px_str("//"), px_int(7LL), px_neg(px_int(2LL)), px_neg(px_int(3LL))}, 5));
    px_srcpos("<top>", 178);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("int%int"), px_str("%"), px_int(7LL), px_int(3LL), px_int(1LL)}, 5));
    px_srcpos("<top>", 179);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("neg%"), px_str("%"), px_neg(px_int(7LL)), px_int(3LL), px_int(2LL)}, 5));
    px_srcpos("<top>", 180);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("pow"), px_str("**"), px_int(2LL), px_int(10LL), px_int(1024LL)}, 5));
    px_srcpos("<top>", 181);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("pow 负指数"), px_str("**"), px_int(2LL), px_neg(px_int(1LL)), px_float(0.5)}, 5));
    px_srcpos("<top>", 183);
    px_set_global("rb_big", px_call(px_get_global("v_arith"), (LXValue[]){px_str("**"), px_int(10LL), px_int(20LL)}, 3));
    px_srcpos("<top>", 184);
    px_set_global("native_big", px_pow(px_int(10LL), px_int(20LL)));
    px_srcpos("<top>", 185);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("pow 大 ok"), px_index(px_get_global("rb_big"), px_str("ok"))}, 2));
    px_srcpos("<top>", 186);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("pow 大 值一致"), ({ LXValue _s17 = px_call(px_get_global("str"), (LXValue[]){px_index(px_get_global("rb_big"), px_str("v"))}, 1); LXValue _s18 = px_call(px_get_global("str"), (LXValue[]){px_get_global("native_big")}, 1); px_eq(_s17, _s18); })}, 2));
    px_srcpos("<top>", 187);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("shl"), px_str("<<"), px_int(1LL), px_int(4LL), px_int(16LL)}, 5));
    px_srcpos("<top>", 188);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("shr"), px_str(">>"), px_int(16LL), px_int(2LL), px_int(4LL)}, 5));
    px_srcpos("<top>", 189);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("shru"), px_str(">>>"), px_neg(px_int(1LL)), px_int(1LL), px_int(9223372036854775807LL)}, 5));
    px_srcpos("<top>", 190);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("and"), px_str("&"), px_int(5LL), px_int(3LL), px_int(1LL)}, 5));
    px_srcpos("<top>", 191);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("or"), px_str("|"), px_int(5LL), px_int(3LL), px_int(7LL)}, 5));
    px_srcpos("<top>", 192);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("xor"), px_str("^"), px_int(5LL), px_int(3LL), px_int(6LL)}, 5));
    px_srcpos("<top>", 193);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("float+int"), px_str("+"), px_float(2.5), px_int(1LL), px_float(3.5)}, 5));
    px_srcpos("<top>", 194);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("float*float"), px_str("*"), px_float(2.5), px_float(2), px_float(5)}, 5));
    px_srcpos("<top>", 195);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("float/"), px_str("/"), px_float(7), px_int(2LL), px_float(3.5)}, 5));
    px_srcpos("<top>", 196);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("float//"), px_str("//"), px_float(5.5), px_int(2LL), px_int(2LL)}, 5));
    px_srcpos("<top>", 197);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("float//neg"), px_str("//"), px_neg(px_float(5.5)), px_int(2LL), px_neg(px_int(3LL))}, 5));
    px_srcpos("<top>", 198);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("float%"), px_str("%"), px_float(5.5), px_int(2LL), px_float(1.5)}, 5));
    px_srcpos("<top>", 199);
    (void)(px_call(px_get_global("check_arith"), (LXValue[]){px_str("float**"), px_str("**"), px_float(2), px_float(0.5), px_float(1.4142135623730951)}, 5));
    px_srcpos("<top>", 206);
    (void)(px_call(px_get_global("check_arith_err"), (LXValue[]){px_str("idiv by zero"), px_str("//"), px_int(7LL), px_int(0LL)}, 4));
    px_srcpos("<top>", 207);
    (void)(px_call(px_get_global("check_arith_err"), (LXValue[]){px_str("mod by zero"), px_str("%"), px_int(7LL), px_int(0LL)}, 4));
    px_srcpos("<top>", 211);
    px_set_global("rz", px_call(px_get_global("v_arith"), (LXValue[]){px_str("/"), px_int(7LL), px_int(0LL)}, 3));
    px_srcpos("<top>", 212);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("div by zero int ok（IEEE，不报错）"), px_index(px_get_global("rz"), px_str("ok"))}, 2));
    px_srcpos("<top>", 213);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("div by zero int → inf"), ({ LXValue _t14 = px_index(px_get_global("rz"), px_str("ok")); px_is_truthy(_t14) ? px_eq(px_call(px_get_global("str"), (LXValue[]){px_index(px_get_global("rz"), px_str("v"))}, 1), px_str("inf")) : _t14; })}, 2));
    px_srcpos("<top>", 214);
    px_set_global("rzn", px_call(px_get_global("v_arith"), (LXValue[]){px_str("/"), px_neg(px_int(7LL)), px_int(0LL)}, 3));
    px_srcpos("<top>", 215);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("div by zero int 负 → -inf"), ({ LXValue _t16 = px_index(px_get_global("rzn"), px_str("ok")); px_is_truthy(_t16) ? px_eq(px_call(px_get_global("str"), (LXValue[]){px_index(px_get_global("rzn"), px_str("v"))}, 1), px_str("-inf")) : _t16; })}, 2));
    px_srcpos("<top>", 216);
    px_set_global("rzf", px_call(px_get_global("v_arith"), (LXValue[]){px_str("/"), px_float(7), px_float(0)}, 3));
    px_srcpos("<top>", 217);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("div by zero float → inf"), ({ LXValue _t18 = px_index(px_get_global("rzf"), px_str("ok")); px_is_truthy(_t18) ? px_eq(px_call(px_get_global("str"), (LXValue[]){px_index(px_get_global("rzf"), px_str("v"))}, 1), px_str("inf")) : _t18; })}, 2));
    px_srcpos("<top>", 218);
    px_set_global("rzz", px_call(px_get_global("v_arith"), (LXValue[]){px_str("/"), px_int(0LL), px_int(0LL)}, 3));
    px_srcpos("<top>", 219);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("0/0 → nan"), ({ LXValue _t20 = px_index(px_get_global("rzz"), px_str("ok")); px_is_truthy(_t20) ? px_eq(px_call(px_get_global("str"), (LXValue[]){px_index(px_get_global("rzz"), px_str("v"))}, 1), px_str("nan")) : _t20; })}, 2));
    px_srcpos("<top>", 220);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("0/0 是 NaN（自反为假）"), ({ LXValue _t21 = px_index(px_get_global("rzz"), px_str("ok")); px_is_truthy(_t21) ? px_ne(px_index(px_get_global("rzz"), px_str("v")), px_index(px_get_global("rzz"), px_str("v"))) : _t21; })}, 2));
    px_srcpos("<top>", 222);
    px_set_global("rs", px_call(px_get_global("v_arith"), (LXValue[]){px_str("*"), px_str("ab"), px_int(3LL)}, 3));
    px_srcpos("<top>", 223);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("str*int 重复"), ({ LXValue _t23 = px_index(px_get_global("rs"), px_str("ok")); px_is_truthy(_t23) ? px_eq(px_index(px_get_global("rs"), px_str("v")), px_str("ababab")) : _t23; })}, 2));
    px_srcpos("<top>", 224);
    px_set_global("rs2", px_call(px_get_global("v_arith"), (LXValue[]){px_str("*"), px_str("ab"), px_int(0LL)}, 3));
    px_srcpos("<top>", 225);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("str*int 0 ⇒ 空串"), ({ LXValue _t25 = px_index(px_get_global("rs2"), px_str("ok")); px_is_truthy(_t25) ? px_eq(px_index(px_get_global("rs2"), px_str("v")), px_str("")) : _t25; })}, 2));
    px_srcpos("<top>", 226);
    (void)(px_call(px_get_global("check_arith_err"), (LXValue[]){px_str("int+str 不支持"), px_str("+"), px_int(1LL), px_str("a")}, 4));
    px_srcpos("<top>", 227);
    (void)(px_call(px_get_global("check_arith_err"), (LXValue[]){px_str("str+int 不支持"), px_str("+"), px_str("a"), px_int(1LL)}, 4));
    px_srcpos("<top>", 228);
    (void)(px_call(px_get_global("check_arith_err"), (LXValue[]){px_str("list+int 不支持"), px_str("+"), px_list_n((LXValue[]){px_int(1LL)}, 1), px_int(1LL)}, 4));
    px_srcpos("<top>", 229);
    (void)(px_call(px_get_global("check_arith_err"), (LXValue[]){px_str("str>> 不支持"), px_str(">>"), px_str("a"), px_int(1LL)}, 4));
    px_srcpos("<top>", 230);
    (void)(px_call(px_get_global("check_arith_err"), (LXValue[]){px_str("float&int 位运算不支持"), px_str("&"), px_float(1.5), px_int(1LL)}, 4));
    px_srcpos("<top>", 231);
    (void)(px_call(px_get_global("check_arith_err"), (LXValue[]){px_str("dict+dict 不支持"), px_str("+"), ({ LXValue _d = px_dict(); { LXValue _k = px_str("a"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } _d; }), ({ LXValue _d = px_dict(); { LXValue _k = px_str("b"); LXValue _v = px_int(2LL); px_dict_set_checked(_d, _k, _v); } _d; })}, 4));
    px_srcpos("<top>", 234);
    px_set_global("r0", px_call(px_get_global("v_arith"), (LXValue[]){px_str("//"), px_int(7LL), px_int(0LL)}, 3));
    px_srcpos("<top>", 235);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("// 除零错误消息"), ({ LXValue _t27 = px_not(px_index(px_get_global("r0"), px_str("ok"))); px_is_truthy(_t27) ? px_eq(px_index(px_get_global("r0"), px_str("err")), px_str("除零错误")) : _t27; })}, 2));
    px_srcpos("<top>", 236);
    px_set_global("r1", px_call(px_get_global("v_arith"), (LXValue[]){px_str("+"), px_int(1LL), px_str("a")}, 3));
    px_srcpos("<top>", 237);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("+ 不支持消息"), ({ LXValue _t29 = px_not(px_index(px_get_global("r1"), px_str("ok"))); px_is_truthy(_t29) ? px_eq(px_index(px_get_global("r1"), px_str("err")), px_str("无法相加: int + string")) : _t29; })}, 2));
    px_srcpos("<top>", 240);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("== v_truthy 真值 ==")}, 1));
    px_srcpos("<top>", 245);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("null"), px_null(), px_bool(false)}, 3));
    px_srcpos("<top>", 246);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("false"), px_bool(false), px_bool(false)}, 3));
    px_srcpos("<top>", 247);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("true"), px_bool(true), px_bool(true)}, 3));
    px_srcpos("<top>", 248);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("0"), px_int(0LL), px_bool(false)}, 3));
    px_srcpos("<top>", 249);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("1"), px_int(1LL), px_bool(true)}, 3));
    px_srcpos("<top>", 250);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("-1"), px_neg(px_int(1LL)), px_bool(true)}, 3));
    px_srcpos("<top>", 251);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("0.0"), px_float(0), px_bool(false)}, 3));
    px_srcpos("<top>", 252);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("0.5"), px_float(0.5), px_bool(true)}, 3));
    px_srcpos("<top>", 253);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("空串"), px_str(""), px_bool(false)}, 3));
    px_srcpos("<top>", 254);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("非空串"), px_str("a"), px_bool(true)}, 3));
    px_srcpos("<top>", 255);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("空list"), px_list_n((LXValue[]){}, 0), px_bool(false)}, 3));
    px_srcpos("<top>", 256);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("非空list"), px_list_n((LXValue[]){px_int(0LL)}, 1), px_bool(true)}, 3));
    px_srcpos("<top>", 257);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("空dict"), px_get_global("ed"), px_bool(false)}, 3));
    px_srcpos("<top>", 258);
    (void)(px_call(px_get_global("check_truthy"), (LXValue[]){px_str("非空dict"), ({ LXValue _d = px_dict(); { LXValue _k = px_str("a"); LXValue _v = px_int(1LL); px_dict_set_checked(_d, _k, _v); } _d; }), px_bool(true)}, 3));
    px_srcpos("<top>", 261);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("")}, 1));
    px_srcpos("<top>", 262);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(({ LXValue _s19 = px_add(px_add(px_str("结果: "), px_call(px_get_global("str"), (LXValue[]){px_get_global("g_pass")}, 1)), px_str(" PASS / ")); LXValue _s20 = px_call(px_get_global("str"), (LXValue[]){px_get_global("g_fail")}, 1); px_add(_s19, _s20); }), px_str(" FAIL"))}, 1));
    px_srcpos("<top>", 263);
    if (px_is_truthy(px_gt(px_get_global("g_fail"), px_int(0LL)))) {
        px_srcpos("<top>", 264);
        (void)(px_call(px_get_global("exit"), (LXValue[]){px_int(1LL)}, 1));
    }
    return px_exit_code_final(0);   // M120（qg-issue 76 E1）
}
