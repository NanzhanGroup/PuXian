/* 由普贤 (PuXian) 编译器自动生成 — px build */
#include "runtime.h"
#include <string.h>
#include <stdio.h>


static LXValue fn_module_search_paths(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("module_search_paths");
    if (nargs < 1) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "module_search_paths", 1, nargs);
    if (nargs > 1) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "module_search_paths", 1, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = px_uninit();
    LXValue _v3 = px_uninit();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue px_err_6_val = px_null();
    int px_err_6_proped = 0;
    px_srcpos("module_search_paths", 20);
    _v2 = px_list_n((LXValue[]){_v1}, 1);
    px_srcpos("module_search_paths", 21);
    _v3 = px_add(_v1, px_str("/.px_modules"));
    px_srcpos("module_search_paths", 22);
    if (px_is_truthy(px_call(px_get_global("exists"), (LXValue[]){_v3}, 1))) {
        px_srcpos("module_search_paths", 23);
        (void)(px_method(_v2, "append", (LXValue[]){_v3}, 1));
        px_srcpos("module_search_paths", 24);
        _v4 = px_call(px_get_global("list_dir"), (LXValue[]){_v3}, 1);
        px_srcpos("module_search_paths", 25);
        LXValue _t7 = _v4;
        int _il1 = px_iter_prepare(_t7);
        for (int _t8 = 0; _t8 < _il1; _t8++) {
            px_iter_ck(_t7, _il1);
            _v5 = px_iter_at(_t7, px_int(_t8));
            px_srcpos("module_search_paths", 26);
            (void)(px_method(_v2, "append", (LXValue[]){_v5}, 1));
            px_iter_ck(_t7, _il1);
        }
    }
    px_srcpos("module_search_paths", 27);
    return _v2;
px_err_6:
    if (px_err_6_proped) return px_err_6_val;
    return px_null();
}

static LXValue fn_module_candidates(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("module_candidates");
    if (nargs < 3) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "module_candidates", 3, nargs);
    if (nargs > 3) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "module_candidates", 3, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue _v7 = px_uninit();
    LXValue px_err_8_val = px_null();
    int px_err_8_proped = 0;
    px_srcpos("module_candidates", 32);
    _v4 = px_list_n((LXValue[]){}, 0);
    px_srcpos("module_candidates", 33);
    if (px_is_truthy(({ LXValue _t10 = px_eq(px_call(px_get_global("len"), (LXValue[]){_v1}, 1), px_int(1LL)); px_is_truthy(_t10) ? ({ LXValue _t9 = px_call(px_get_global("contains"), (LXValue[]){px_index(_v1, px_int(0LL)), px_str("/")}, 2); px_is_truthy(_t9) ? _t9 : px_call(px_get_global("contains"), (LXValue[]){px_index(_v1, px_int(0LL)), px_str(".px")}, 2); }) : _t10; }))) {
        px_srcpos("module_candidates", 35);
        (void)(px_method(_v4, "append", (LXValue[]){px_add(px_add(_v2, px_str("/")), px_index(_v1, px_int(0LL)))}, 1));
        px_srcpos("module_candidates", 36);
        return _v4;
    }
    px_srcpos("module_candidates", 37);
    if (px_is_truthy(px_eq(px_index(_v1, px_int(0LL)), px_str("std")))) {
        px_srcpos("module_candidates", 39);
        _v5 = _v3;
        px_srcpos("module_candidates", 40);
        LXValue _t11 = px_call(px_get_global("range"), (LXValue[]){px_int(1LL), px_call(px_get_global("len"), (LXValue[]){_v1}, 1)}, 2);
        int _il2 = px_iter_prepare(_t11);
        for (int _t12 = 0; _t12 < _il2; _t12++) {
            px_iter_ck(_t11, _il2);
            _v6 = px_iter_at(_t11, px_int(_t12));
            px_srcpos("module_candidates", 41);
             _v5 = px_add(px_add(_v5, px_str("/")), px_index(_v1, _v6));
            px_iter_ck(_t11, _il2);
        }
        px_srcpos("module_candidates", 42);
        (void)(px_method(_v4, "append", (LXValue[]){px_add(_v5, px_str(".px"))}, 1));
        px_srcpos("module_candidates", 43);
        (void)(px_method(_v4, "append", (LXValue[]){px_add(_v5, px_str("/mod.px"))}, 1));
        px_srcpos("module_candidates", 44);
        return _v4;
    }
    px_srcpos("module_candidates", 47);
    _v5 = _v2;
    px_srcpos("module_candidates", 48);
    LXValue _t13 = _v1;
    int _il3 = px_iter_prepare(_t13);
    for (int _t14 = 0; _t14 < _il3; _t14++) {
        px_iter_ck(_t13, _il3);
        _v7 = px_iter_at(_t13, px_int(_t14));
        px_srcpos("module_candidates", 49);
         _v5 = px_add(px_add(_v5, px_str("/")), _v7);
        px_iter_ck(_t13, _il3);
    }
    px_srcpos("module_candidates", 50);
    (void)(px_method(_v4, "append", (LXValue[]){px_add(_v5, px_str(".px"))}, 1));
    px_srcpos("module_candidates", 51);
    (void)(px_method(_v4, "append", (LXValue[]){px_add(_v5, px_str("/mod.px"))}, 1));
    px_srcpos("module_candidates", 52);
    return _v4;
px_err_8:
    if (px_err_8_proped) return px_err_8_val;
    return px_null();
}

static LXValue fn_module_find(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("module_find");
    if (nargs < 3) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "module_find", 3, nargs);
    if (nargs > 3) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "module_find", 3, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue px_err_6_val = px_null();
    int px_err_6_proped = 0;
    px_srcpos("module_find", 55);
    _v4 = px_call(px_get_global("module_candidates"), (LXValue[]){_v1, _v2, _v3}, 3);
    px_srcpos("module_find", 56);
    LXValue _t7 = _v4;
    int _il4 = px_iter_prepare(_t7);
    for (int _t8 = 0; _t8 < _il4; _t8++) {
        px_iter_ck(_t7, _il4);
        _v5 = px_iter_at(_t7, px_int(_t8));
        px_srcpos("module_find", 57);
        if (px_is_truthy(px_call(px_get_global("exists"), (LXValue[]){_v5}, 1))) {
            px_srcpos("module_find", 58);
            return _v5;
        }
        px_iter_ck(_t7, _il4);
    }
    px_srcpos("module_find", 59);
    return px_null();
px_err_6:
    if (px_err_6_proped) return px_err_6_val;
    return px_null();
}

static LXValue fn_loader_new(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("loader_new");
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "loader_new", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "loader_new", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue px_err_3_val = px_null();
    int px_err_3_proped = 0;
    px_srcpos("loader_new", 63);
    return ({ LXValue _d = px_dict(); { LXValue _k = px_str("base_dir"); LXValue _v = _v1; px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("stdlib"); LXValue _v = _v2; px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("search_paths"); LXValue _v = px_call(px_get_global("module_search_paths"), (LXValue[]){_v1}, 1); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("loaded"); LXValue _v = ({ LXValue _d = px_dict(); { LXValue _k = px_str("_"); LXValue _v = px_int(0LL); px_dict_set_checked(_d, _k, _v); } _d; }); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("stack"); LXValue _v = px_list_n((LXValue[]){}, 0); px_dict_set_checked(_d, _k, _v); } _d; });
px_err_3:
    if (px_err_3_proped) return px_err_3_val;
    return px_null();
}

static LXValue fn_loader_mark_loaded(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("loader_mark_loaded");
    if (nargs < 3) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "loader_mark_loaded", 3, nargs);
    if (nargs > 3) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "loader_mark_loaded", 3, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue _v4 = px_uninit();
    LXValue px_err_5_val = px_null();
    int px_err_5_proped = 0;
    px_srcpos("loader_mark_loaded", 72);
    _v4 = px_index(_v1, px_str("loaded"));
    px_srcpos("loader_mark_loaded", 73);
    if (px_is_truthy(px_method(_v4, "has", (LXValue[]){px_str("_")}, 1))) {
        px_srcpos("loader_mark_loaded", 74);
        (void)(px_method(_v4, "remove", (LXValue[]){px_str("_")}, 1));
    }
    px_srcpos("loader_mark_loaded", 75);
    px_index_set(_v4, _v2, _v3);
px_err_5:
    if (px_err_5_proped) return px_err_5_val;
    return px_null();
}

static LXValue fn_loader_is_loaded(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("loader_is_loaded");
    if (nargs < 2) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "loader_is_loaded", 2, nargs);
    if (nargs > 2) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "loader_is_loaded", 2, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = px_uninit();
    LXValue px_err_4_val = px_null();
    int px_err_4_proped = 0;
    px_srcpos("loader_is_loaded", 78);
    _v3 = px_index(_v1, px_str("loaded"));
    px_srcpos("loader_is_loaded", 79);
    if (px_is_truthy(px_method(_v3, "has", (LXValue[]){px_str("_")}, 1))) {
        px_srcpos("loader_is_loaded", 80);
        return px_bool(false);
    }
    px_srcpos("loader_is_loaded", 81);
    return px_method(_v3, "has", (LXValue[]){_v2}, 1);
px_err_4:
    if (px_err_4_proped) return px_err_4_val;
    return px_null();
}

static LXValue fn_loader_load(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    px_srcfunc("loader_load");
    if (nargs < 3) px_error("R1005: 调用 %s 参数不足: 需 %d 给 %d", "loader_load", 3, nargs);
    if (nargs > 3) px_error("R1005: 调用 %s 参数过多: 最多 %d 给 %d", "loader_load", 3, nargs);
    LXValue _v1 = (nargs > 0) ? args[0] : px_null();
    LXValue _v2 = (nargs > 1) ? args[1] : px_null();
    LXValue _v3 = (nargs > 2) ? args[2] : px_null();
    LXValue _v4 = px_uninit();
    LXValue _v5 = px_uninit();
    LXValue _v6 = px_uninit();
    LXValue _v7 = px_uninit();
    LXValue px_err_8_val = px_null();
    int px_err_8_proped = 0;
    px_srcpos("loader_load", 87);
    if (px_is_truthy(px_eq(px_call(px_get_global("len"), (LXValue[]){_v2}, 1), px_int(0LL)))) {
        px_srcpos("loader_load", 88);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_str("空模块"); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("loader_load", 89);
    _v4 = px_call(px_get_global("join"), (LXValue[]){px_str("."), _v2}, 2);
    px_srcpos("loader_load", 91);
    if (px_is_truthy(px_call(px_get_global("loader_is_loaded"), (LXValue[]){_v1, _v4}, 2))) {
        px_srcpos("loader_load", 92);
        _v5 = px_index(_v1, px_str("loaded"));
        px_srcpos("loader_load", 93);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("path"); LXValue _v = px_index(_v5, _v4); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("cached"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("loader_load", 95);
    if (px_is_truthy(px_call(px_get_global("contains"), (LXValue[]){px_index(_v1, px_str("stack")), _v4}, 2))) {
        px_srcpos("loader_load", 96);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_add(px_str("循环导入: "), _v4); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("loader_load", 98);
    _v6 = px_null();
    px_srcpos("loader_load", 99);
    if (px_is_truthy(px_eq(px_index(_v2, px_int(0LL)), px_str("std")))) {
        px_srcpos("loader_load", 100);
         _v6 = px_call(px_get_global("module_find"), (LXValue[]){_v2, _v3, px_index(_v1, px_str("stdlib"))}, 3);
    }
    else {
        px_srcpos("loader_load", 103);
        LXValue _t9 = px_index(_v1, px_str("search_paths"));
        int _il5 = px_iter_prepare(_t9);
        for (int _t10 = 0; _t10 < _il5; _t10++) {
            px_iter_ck(_t9, _il5);
            _v7 = px_iter_at(_t9, px_int(_t10));
            px_srcpos("loader_load", 104);
             _v6 = px_call(px_get_global("module_find"), (LXValue[]){_v2, _v7, px_index(_v1, px_str("stdlib"))}, 3);
            px_srcpos("loader_load", 105);
            if (px_is_truthy(px_ne(_v6, px_null()))) {
                px_srcpos("loader_load", 106);
                break;
            }
            px_iter_ck(_t9, _il5);
        }
    }
    px_srcpos("loader_load", 107);
    if (px_is_truthy(px_eq(_v6, px_null()))) {
        px_srcpos("loader_load", 108);
        if (px_is_truthy(px_ne(px_index(_v2, px_int(0LL)), px_str("std")))) {
            px_srcpos("loader_load", 109);
            return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_add(px_add(px_str("[module] 警告: 找不到模块 '"), _v4), px_str("'（已跳过）")); px_dict_set_checked(_d, _k, _v); } _d; });
        }
        px_srcpos("loader_load", 111);
        return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("err"); LXValue _v = px_str(""); px_dict_set_checked(_d, _k, _v); } _d; });
    }
    px_srcpos("loader_load", 112);
    (void)(px_call(px_get_global("loader_mark_loaded"), (LXValue[]){_v1, _v4, _v6}, 3));
    px_srcpos("loader_load", 113);
    return ({ LXValue _d = px_dict(); { LXValue _k = px_str("ok"); LXValue _v = px_bool(true); px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("path"); LXValue _v = _v6; px_dict_set_checked(_d, _k, _v); } { LXValue _k = px_str("cached"); LXValue _v = px_bool(false); px_dict_set_checked(_d, _k, _v); } _d; });
px_err_8:
    if (px_err_8_proped) return px_err_8_val;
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
    px_srcpos("check", 17);
    if (px_is_truthy(_v2)) {
        px_srcpos("check", 18);
        px_set_global("g_pass", px_add(px_get_global("g_pass"), px_int(1LL)));
        px_srcpos("check", 19);
        (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("[PASS] "), _v1)}, 1));
    }
    else {
        px_srcpos("check", 21);
        px_set_global("g_fail", px_add(px_get_global("g_fail"), px_int(1LL)));
        px_srcpos("check", 22);
        (void)(px_call(px_get_global("print"), (LXValue[]){px_add(px_str("[FAIL] "), _v1)}, 1));
    }
px_err_3:
    if (px_err_3_proped) return px_err_3_val;
    return px_null();
}

int main(int argc, char** argv) {
    px_args_init(argc, argv);
    px_register_builtins();
    px_set_global("module_search_paths", px_func("module_search_paths", fn_module_search_paths, NULL));
    px_set_global("module_candidates", px_func("module_candidates", fn_module_candidates, NULL));
    px_set_global("module_find", px_func("module_find", fn_module_find, NULL));
    px_set_global("loader_new", px_func("loader_new", fn_loader_new, NULL));
    px_set_global("loader_mark_loaded", px_func("loader_mark_loaded", fn_loader_mark_loaded, NULL));
    px_set_global("loader_is_loaded", px_func("loader_is_loaded", fn_loader_is_loaded, NULL));
    px_set_global("loader_load", px_func("loader_load", fn_loader_load, NULL));
    px_set_global("check", px_func("check", fn_check, NULL));
    px_srcpos("<top>", 13);
    px_set_global("g_pass", px_int(0LL));
    px_srcpos("<top>", 14);
    px_set_global("g_fail", px_int(0LL));
    px_srcpos("<top>", 24);
    px_set_global("BASE", px_str("/tmp/px_m5_modtest"));
    px_srcpos("<top>", 25);
    px_set_global("STDLIB", px_add(px_get_global("BASE"), px_str("/stdlib")));
    px_srcpos("<top>", 28);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("== module_candidates 候选路径 ==")}, 1));
    px_srcpos("<top>", 30);
    px_set_global("c1", px_call(px_get_global("module_candidates"), (LXValue[]){px_list_n((LXValue[]){px_str("sub/file.px")}, 1), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 31);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("相对路径候选"), px_eq(px_get_global("c1"), px_list_n((LXValue[]){px_add(px_get_global("BASE"), px_str("/sub/file.px"))}, 1))}, 2));
    px_srcpos("<top>", 33);
    px_set_global("c1b", px_call(px_get_global("module_candidates"), (LXValue[]){px_list_n((LXValue[]){px_str("dir/x.px")}, 1), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 34);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("相对路径含.px"), px_eq(px_get_global("c1b"), px_list_n((LXValue[]){px_add(px_get_global("BASE"), px_str("/dir/x.px"))}, 1))}, 2));
    px_srcpos("<top>", 36);
    px_set_global("c2", px_call(px_get_global("module_candidates"), (LXValue[]){px_list_n((LXValue[]){px_str("std"), px_str("a"), px_str("b")}, 3), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 37);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("std 候选"), px_eq(px_get_global("c2"), px_list_n((LXValue[]){px_add(px_get_global("STDLIB"), px_str("/a/b.px")), px_add(px_get_global("STDLIB"), px_str("/a/b/mod.px"))}, 2))}, 2));
    px_srcpos("<top>", 39);
    px_set_global("c2b", px_call(px_get_global("module_candidates"), (LXValue[]){px_list_n((LXValue[]){px_str("std"), px_str("collections")}, 2), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 40);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("std 单层候选"), px_eq(px_get_global("c2b"), px_list_n((LXValue[]){px_add(px_get_global("STDLIB"), px_str("/collections.px")), px_add(px_get_global("STDLIB"), px_str("/collections/mod.px"))}, 2))}, 2));
    px_srcpos("<top>", 42);
    px_set_global("c3", px_call(px_get_global("module_candidates"), (LXValue[]){px_list_n((LXValue[]){px_str("pkg"), px_str("tools")}, 2), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 43);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("用户点分候选"), px_eq(px_get_global("c3"), px_list_n((LXValue[]){px_add(px_get_global("BASE"), px_str("/pkg/tools.px")), px_add(px_get_global("BASE"), px_str("/pkg/tools/mod.px"))}, 2))}, 2));
    px_srcpos("<top>", 45);
    px_set_global("c4", px_call(px_get_global("module_candidates"), (LXValue[]){px_list_n((LXValue[]){px_str("mylib")}, 1), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 46);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("用户单段候选"), px_eq(px_get_global("c4"), px_list_n((LXValue[]){px_add(px_get_global("BASE"), px_str("/mylib.px")), px_add(px_get_global("BASE"), px_str("/mylib/mod.px"))}, 2))}, 2));
    px_srcpos("<top>", 48);
    px_set_global("c5", px_call(px_get_global("module_candidates"), (LXValue[]){px_list_n((LXValue[]){px_str("lib")}, 1), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 49);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("用户 mod.px 候选"), px_eq(px_get_global("c5"), px_list_n((LXValue[]){px_add(px_get_global("BASE"), px_str("/lib.px")), px_add(px_get_global("BASE"), px_str("/lib/mod.px"))}, 2))}, 2));
    px_srcpos("<top>", 52);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("== module_find 存在性查找 ==")}, 1));
    px_srcpos("<top>", 53);
    px_set_global("f1", px_call(px_get_global("module_find"), (LXValue[]){px_list_n((LXValue[]){px_str("mylib")}, 1), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 54);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("find 单段文件"), px_eq(px_get_global("f1"), px_add(px_get_global("BASE"), px_str("/mylib.px")))}, 2));
    px_srcpos("<top>", 55);
    px_set_global("f2", px_call(px_get_global("module_find"), (LXValue[]){px_list_n((LXValue[]){px_str("pkg"), px_str("tools")}, 2), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 56);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("find 点分文件"), px_eq(px_get_global("f2"), px_add(px_get_global("BASE"), px_str("/pkg/tools.px")))}, 2));
    px_srcpos("<top>", 57);
    px_set_global("f3", px_call(px_get_global("module_find"), (LXValue[]){px_list_n((LXValue[]){px_str("lib")}, 1), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 58);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("find mod.px 目录"), px_eq(px_get_global("f3"), px_add(px_get_global("BASE"), px_str("/lib/mod.px")))}, 2));
    px_srcpos("<top>", 59);
    px_set_global("f4", px_call(px_get_global("module_find"), (LXValue[]){px_list_n((LXValue[]){px_str("std"), px_str("collections")}, 2), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 60);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("find std 模块"), px_eq(px_get_global("f4"), px_add(px_get_global("STDLIB"), px_str("/collections.px")))}, 2));
    px_srcpos("<top>", 61);
    px_set_global("f5", px_call(px_get_global("module_find"), (LXValue[]){px_list_n((LXValue[]){px_str("nope")}, 1), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 62);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("find 不存在 null"), px_eq(px_get_global("f5"), px_null())}, 2));
    px_srcpos("<top>", 63);
    px_set_global("f6", px_call(px_get_global("module_find"), (LXValue[]){px_list_n((LXValue[]){px_str("missing/file.px")}, 1), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 64);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("find 相对路径不存在"), px_eq(px_get_global("f6"), px_null())}, 2));
    px_srcpos("<top>", 65);
    px_set_global("f7", px_call(px_get_global("module_find"), (LXValue[]){px_list_n((LXValue[]){px_str("std"), px_str("nope")}, 2), px_get_global("BASE"), px_get_global("STDLIB")}, 3));
    px_srcpos("<top>", 66);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("find std 不存在"), px_eq(px_get_global("f7"), px_null())}, 2));
    px_srcpos("<top>", 69);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("== loader 缓存与循环检测 ==")}, 1));
    px_srcpos("<top>", 70);
    px_set_global("ld", px_call(px_get_global("loader_new"), (LXValue[]){px_get_global("BASE"), px_get_global("STDLIB")}, 2));
    px_srcpos("<top>", 71);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("loader loaded 初始未加载"), px_not(px_call(px_get_global("loader_is_loaded"), (LXValue[]){px_get_global("ld"), px_str("mylib")}, 2))}, 2));
    px_srcpos("<top>", 72);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("loader search_paths 含 base"), px_eq(px_index(px_index(px_get_global("ld"), px_str("search_paths")), px_int(0LL)), px_get_global("BASE"))}, 2));
    px_srcpos("<top>", 75);
    px_set_global("r1", px_call(px_get_global("loader_load"), (LXValue[]){px_get_global("ld"), px_list_n((LXValue[]){px_str("mylib")}, 1), px_get_global("BASE")}, 3));
    px_srcpos("<top>", 76);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("首次加载 ok"), px_index(px_get_global("r1"), px_str("ok"))}, 2));
    px_srcpos("<top>", 77);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("首次加载非缓存"), px_not(px_index(px_get_global("r1"), px_str("cached")))}, 2));
    px_srcpos("<top>", 78);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("首次加载路径"), px_eq(px_index(px_get_global("r1"), px_str("path")), px_add(px_get_global("BASE"), px_str("/mylib.px")))}, 2));
    px_srcpos("<top>", 81);
    px_set_global("r2", px_call(px_get_global("loader_load"), (LXValue[]){px_get_global("ld"), px_list_n((LXValue[]){px_str("mylib")}, 1), px_get_global("BASE")}, 3));
    px_srcpos("<top>", 82);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("二次加载 cached"), ({ LXValue _t22 = px_index(px_get_global("r2"), px_str("ok")); px_is_truthy(_t22) ? px_index(px_get_global("r2"), px_str("cached")) : _t22; })}, 2));
    px_srcpos("<top>", 85);
    px_set_global("r3", px_call(px_get_global("loader_load"), (LXValue[]){px_get_global("ld"), px_list_n((LXValue[]){px_str("ghost")}, 1), px_get_global("BASE")}, 3));
    px_srcpos("<top>", 86);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("缺失用户模块 err"), px_not(px_index(px_get_global("r3"), px_str("ok")))}, 2));
    px_srcpos("<top>", 87);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("缺失警告消息"), px_call(px_get_global("contains"), (LXValue[]){px_index(px_get_global("r3"), px_str("err")), px_str("找不到模块 'ghost'")}, 2)}, 2));
    px_srcpos("<top>", 90);
    px_set_global("r4", px_call(px_get_global("loader_load"), (LXValue[]){px_get_global("ld"), px_list_n((LXValue[]){px_str("std"), px_str("nope")}, 2), px_get_global("BASE")}, 3));
    px_srcpos("<top>", 91);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("std 缺失静默"), ({ LXValue _t25 = px_not(px_index(px_get_global("r4"), px_str("ok"))); px_is_truthy(_t25) ? px_eq(px_index(px_get_global("r4"), px_str("err")), px_str("")) : _t25; })}, 2));
    px_srcpos("<top>", 94);
    px_set_global("ld2", px_call(px_get_global("loader_new"), (LXValue[]){px_get_global("BASE"), px_get_global("STDLIB")}, 2));
    px_srcpos("<top>", 95);
    (void)(px_method(px_index(px_get_global("ld2"), px_str("stack")), "append", (LXValue[]){px_str("a.b")}, 1));
    px_srcpos("<top>", 96);
    px_set_global("r5", px_call(px_get_global("loader_load"), (LXValue[]){px_get_global("ld2"), px_list_n((LXValue[]){px_str("a"), px_str("b")}, 2), px_get_global("BASE")}, 3));
    px_srcpos("<top>", 97);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("循环导入检测"), ({ LXValue _t28 = px_not(px_index(px_get_global("r5"), px_str("ok"))); px_is_truthy(_t28) ? px_call(px_get_global("contains"), (LXValue[]){px_index(px_get_global("r5"), px_str("err")), px_str("循环导入: a.b")}, 2) : _t28; })}, 2));
    px_srcpos("<top>", 99);
    px_index_set(px_get_global("ld2"), px_str("stack"), px_list_n((LXValue[]){}, 0));
    px_srcpos("<top>", 100);
    px_set_global("r6", px_call(px_get_global("loader_load"), (LXValue[]){px_get_global("ld2"), px_list_n((LXValue[]){px_str("mylib")}, 1), px_get_global("BASE")}, 3));
    px_srcpos("<top>", 101);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("弹栈后可加载"), px_index(px_get_global("r6"), px_str("ok"))}, 2));
    px_srcpos("<top>", 104);
    px_set_global("r7", px_call(px_get_global("loader_load"), (LXValue[]){px_get_global("ld2"), px_list_n((LXValue[]){}, 0), px_get_global("BASE")}, 3));
    px_srcpos("<top>", 105);
    (void)(px_call(px_get_global("check"), (LXValue[]){px_str("空模块 err"), px_not(px_index(px_get_global("r7"), px_str("ok")))}, 2));
    px_srcpos("<top>", 108);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_str("")}, 1));
    px_srcpos("<top>", 109);
    (void)(px_call(px_get_global("print"), (LXValue[]){px_add(({ LXValue _s1 = px_add(px_add(px_str("结果: "), px_call(px_get_global("str"), (LXValue[]){px_get_global("g_pass")}, 1)), px_str(" PASS / ")); LXValue _s2 = px_call(px_get_global("str"), (LXValue[]){px_get_global("g_fail")}, 1); px_add(_s1, _s2); }), px_str(" FAIL"))}, 1));
    px_srcpos("<top>", 110);
    if (px_is_truthy(px_gt(px_get_global("g_fail"), px_int(0LL)))) {
        px_srcpos("<top>", 111);
        (void)(px_call(px_get_global("exit"), (LXValue[]){px_int(1LL)}, 1));
    }
    return px_exit_code_final(0);   // M120（qg-issue 76 E1）
}
