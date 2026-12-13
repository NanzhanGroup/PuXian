#!/usr/bin/env bash
# lib_fnsha.sh —— 自举对拍「函数级分区哈希索引」（D1225 · M512）
# ---------------------------------------------------------------------------
# 背景：selfhost/golden/compiler.c 是自举逐字节对拍的度量尺（23916 行 / 352 个函数）。
#   对拍只报「整份不相等 + unified diff」⇒ 万行噪声里人工定位要 30–60 分钟（M507/M508 各撞一次）。
#   本库给它加一层「按函数 sha16」的定位：终审仍是逐字节相等，fnsha 只回答「哪个函数变了」。
#
# 口径（2026-12-13 实测 ce52884a）：
#   static 函数 351 个 + main 1 个 = 352；顶格 `}` 恰 352 个 ⇒ 一一对应，无需解析 C。
#   函数名 = 定义行里 `(` 前最后一个标识符（static LXValue fn_peek3( → fn_peek3；int main( → main）。
#
# 用法：source 后调用
#   fn_sha_index <file>           → 每行 "<name> <sha16>"（按出现顺序）
#   fn_compare <golden> <actual>  → DIFF / ONLY-GOLDEN / ONLY-ACTUAL；全等则无输出
#   fn_block <file> <name> <out>  → 抽单个函数块（给 unified diff 用）
#   fn_count <file>               → 函数块数
set -u

_fn_split() { # $1=file $2=outdir → 打印 "<idx>\t<name>"（同时把每块写成 <idx>.fn）
    local f=$1 dir=$2
    mkdir -p "$dir" || return 2
    awk -v dir="$dir" '
        BEGIN { idx=0; inb=0 }
        /^(static [A-Za-z_]|int main\()/ && !inb {
            idx++; inb=1
            n=$0; sub(/^[^(]*[ *]/, "", n); sub(/\(.*/, "", n)
            fn = dir "/" idx ".fn"
        }
        inb { print > fn }
        inb && /^}$/ { close(fn); print idx "\t" n; inb=0 }
    ' "$f"
}

fn_count() { # $1=file
    local d n
    d="$(mktemp -d)" || return 2
    n="$(_fn_split "$1" "$d" | wc -l)"
    rm -rf "$d"
    printf '%s' "$n"
}

fn_sha_index() { # $1=file
    local f=$1 d map i n
    d="$(mktemp -d)" || return 2
    map="$d/map"
    _fn_split "$f" "$d" > "$map" || { rm -rf "$d"; return 2; }
    while IFS=$'\t' read -r i n; do
        [ -n "${i:-}" ] || continue
        printf '%s %s\n' "$n" "$(sha256sum "$d/$i.fn" 2>/dev/null | cut -c1-16)"
    done < "$map"
    rm -rf "$d"
}

fn_compare() { # $1=golden $2=actual
    local g a gt at
    gt="$(mktemp)"; at="$(mktemp)"
    fn_sha_index "$1" > "$gt" || { rm -f "$gt" "$at"; return 2; }
    fn_sha_index "$2" > "$at" || { rm -f "$gt" "$at"; return 2; }
    awk 'NR==FNR { g[$1]=$2; ord[++n]=$1; seen[$1]=1; next }
         { a[$1]=$2 }
         END {
            for (i=1;i<=n;i++) { k=ord[i]; if (!(k in a)) print "ONLY-GOLDEN " k
                                 else if (a[k]!=g[k]) print "DIFF " k " " g[k] " " a[k] }
            for (k in a) if (!(k in seen)) print "ONLY-ACTUAL " k
         }' "$gt" "$at"
    rm -f "$gt" "$at"
}

fn_block() { # $1=file $2=name $3=out
    local f=$1 want=$2 out=$3 d i n
    d="$(mktemp -d)" || return 2
    _fn_split "$f" "$d" > "$d/map" || { rm -rf "$d"; return 2; }
    while IFS=$'\t' read -r i n; do
        if [ "$n" = "$want" ]; then cp "$d/$i.fn" "$out"; rm -rf "$d"; return 0; fi
    done < "$d/map"
    rm -rf "$d"; return 1
}
