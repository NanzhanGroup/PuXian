// 普贤 (PuXian) M452（缺陷 952 · 晨曦报告 P0）：**字体渲染内建**
//
// 由来：stdlib/gfx.px 只有 5×7 位图 36 个字符（0-9 A-Z . - 空格 ?，小写转大写、未知转 ?），
//   中文、任意字号、任意字体全都做不到；纯 .px 也解不了 TrueType 表（glyf 二次贝塞尔光栅化）。
//   本文件引入 stb_truetype 做 native 面：font_load / font_metrics / font_text_size /
//   font_render / font_close。
//
// 第三方引入记录（循 tweetnacl / stb_image 先例：来源 / 版本 / 许可 / sha256 写入源码）：
//   源码    https://raw.githubusercontent.com/nothings/stb/master/stb_truetype.h
//   版本    stb_truetype.h - v1.28 - public domain（作者 Sean Barrett / RAD Game Tools）
//   路径    runtime/third_party/stb/stb_truetype.h（本地未改动，逐字节与上游一致）
//   sha256  428cfe93520f2aed5e413a220b0db5bba5b17e2ebe5a64e4a8efa9eeeb67ec5f
//   ⚠️ 上游自述「NO SECURITY GUARANTEE -- DO NOT USE THIS ON UNTRUSTED FONT FILES」：
//      字体文件的偏移表**不做范围校验**，恶意字体会越界读。故本门只适合**可信字体**
//      （随程序下发 / 运维放置），不接受最终用户上传的任意字体 —— 见下文「边界」。
//
// ---- API 契约（全部 native；错误一律可判定）----
//   font_load(data: str|bytes[, index: int]) → dict{ok:true,id,index,upem,ascent,descent,
//                                                    line_gap,num_glyphs,bytes}
//         | Err("font: ...")
//       str   = 字体文件路径（运行时读盘；≤64MB）
//       bytes = 字体文件内容（**入口即整份拷贝**：调用方的 bytes 之后被回收也不影响句柄）
//       index = .ttc 字体集合内的序号（默认 0；.ttf 传非 0 ⇒ Err 响亮）
//   font_metrics(id: int[, px: int]) → dict{upem,ascent,descent,line_gap,num_glyphs}
//         + px 时追加 {px,ascent_px,descent_px,line_gap_px,line_height_px}
//   font_text_size(id: int, text: str, px: int) → dict{w,h,advance,lines,missing,
//                                                     px,ascent_px,descent_px,line_height_px}
//   font_render(id: int, text: str, px: int[, opts: dict]) → dict{w,h,pixels:bytes(RGBA),
//                                                              missing,lines,baseline}
//       opts {"color": 0xRRGGBB（默认白）, "bg": 0xRRGGBB（缺省不填 ⇒ 透明底）}
//   font_close(id: int) → bool（幂等：重复关 / 无效 id 返回 false，不报错）
//
// ---- 布局口径（判据就按这段算，跨平台逐字节可复现）----
//   scale      = px / upem（stbtt_ScaleForMappingEmToPixels）—— **px 是 em 尺寸**，
//                与 CSS font-size / PIL font_size / FreeType set_pixel_sizes 同口径
//   ascent_px  = round(ascender  * scale)      round(v) = (int)(v + 0.5f)，v ≥ 0
//   descent_px = round(-descender * scale)     descender 在 vmetrics 里是负数 ⇒ 取正数返回
//   gap_px     = round(lineGap   * scale)
//   line_h_px  = ascent_px + descent_px + gap_px
//   advance    = Σ **整像素化**的字符前进量 + Σ 整像素化的字偶距（kern 表；无表 ⇒ 0）
//                每格 = round(units × scale) —— 与 FreeType/PIL 默认（不关闭 hinting 的整数推进）
//                同口径（例：DejaVuSans @32px 「Hello」= 24+20+9+9+20 = 82.0，与 PIL getlength 逐值相等）
//                **w = ceil(advance)**（逐行取最大值）
//   h          = 行数 × line_h_px；空串 ⇒ {w:0,h:0,lines:0}
//   基线 y     = ascent_px + (行号-1) × line_h_px（第 1 行基线 = ascent_px）
//   光栅化     stbtt_GetGlyphBitmap（box filter 抗锯齿；无 hinting、无亚像素）
//   ⇒ 同一字体同一串同一 px，**任何机器结果逐字节一致**（像素值不经过浮点累积）。
//
// ---- 边界（如实写死，不做"支持"的全域表述）----
//   · 只支持 **TrueType glyf 轮廓**（.ttf / .ttc）。OTF / CFF（sfnt 标签 OTTO）
//     **不支持**，加载时点名报错 —— 要支持须引 FreeType，与「静态单文件零依赖」冲突，明确不做。
//   · 不做连字 / 双向文本 / 复杂文字整形（阿拉伯文、天城文等的字形替换链）——
//     只做「码位 → 字形索引 → 前进量 → 位图」的直排。
//   · 缺字（cmap 里查不到 ⇒ 字形 0 .notdef）不报错，但**计数**回给调用方（missing），
//     渲染出来就是 .notdef 的形状（通常是空框/空白），调用方能据此判断字体覆盖不足。
//   · 画布宽 = ceil(advance)：斜体/花体的**超出笔宽的墨迹会被裁掉**（要完整墨迹请自行加 padding）。
//   · 字体句柄表固定 16 槽（字体常几百 KB～几 MB）；句柄操作进程内串行（持锁）。
//   · 文本必须是**合法 UTF-8**，非法字节响亮报错（不静默替换 U+FFFD）。
//   · px 取值 1..512；渲染上限：边长 ≤ 16384 且 总像素 ≤ 6400 万（RGBA ≤ 256MB）。
//
// ---- 字面量口径 ----
//   「字体文件不入 runtime」：本文件只认调用方给的路径 / bytes，不内置任何字体。
//   selfhost/assets/fonts/DejaVuSans.ttf 是**门夹具**（门要自包含、CI runner 上没有系统字体），
//   不参与 runtime 编译、不进内核产物。
#include "runtime.h"

#define STB_TRUETYPE_IMPLEMENTATION
#include "stb_truetype.h"

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef PX_NO_FONT

#define FONT_MAX_SLOTS 16
#define FONT_FILE_MAX ((size_t)64 * 1024 * 1024)   // 字体文件上限 64MB
#define FONT_PX_MIN 1
#define FONT_PX_MAX 512
#define FONT_SIDE_MAX 16384
#define FONT_PIXELS_MAX ((int64_t)64000000)        // w×h 上限（RGBA = 256MB）

typedef struct {
    int used;
    unsigned char* data;      // 字体文件副本（stbtt 只引用指针不拷贝 ⇒ 必须自己持有；关闭时释放）
    size_t len;
    stbtt_fontinfo info;
    int index;                // .ttc 内序号（.ttf 恒 0）
    int num_glyphs;
    int ascender, descender, line_gap, upem;
} FontSlot;

static FontSlot g_font_slots[FONT_MAX_SLOTS];
static pthread_mutex_t g_font_mu = PTHREAD_MUTEX_INITIALIZER;

// ---- 句柄（1 起；0 = 无效）。以下两个函数要求调用方持 g_font_mu ----
static FontSlot* font_slot_at(int64_t id) {
    FontSlot* s;
    if (id < 1 || id > FONT_MAX_SLOTS) return NULL;
    s = &g_font_slots[id - 1];
    return s->used ? s : NULL;
}

static FontSlot* font_alloc_slot(void) {
    int i;
    for (i = 0; i < FONT_MAX_SLOTS; i++) {
        if (!g_font_slots[i].used) {
            memset(&g_font_slots[i], 0, sizeof g_font_slots[i]);
            g_font_slots[i].used = 1;
            return &g_font_slots[i];
        }
    }
    return NULL;
}

// ---- 读文件（≤64MB；返回 malloc 缓冲，调用方 free）----
static unsigned char* font_read_file(const char* path, size_t* outlen) {
    FILE* f = fopen(path, "rb");
    long n;
    unsigned char* buf;
    if (!f) return NULL;
    if (fseek(f, 0, SEEK_END) != 0) { fclose(f); return NULL; }
    n = ftell(f);
    if (n <= 0 || (size_t)n > FONT_FILE_MAX) { fclose(f); return NULL; }
    if (fseek(f, 0, SEEK_SET) != 0) { fclose(f); return NULL; }
    buf = (unsigned char*)malloc((size_t)n);
    if (!buf) { fclose(f); return NULL; }
    if (fread(buf, 1, (size_t)n, f) != (size_t)n) { free(buf); fclose(f); return NULL; }
    fclose(f);
    *outlen = (size_t)n;
    return buf;
}

// ---- 严格 UTF-8 解码：拒绝过长编码 / 代理区 / >U+10FFFF / 截断。1=取到,0=到头,-1=非法 ----
static int font_utf8_next(const unsigned char* s, size_t n, size_t* i, uint32_t* cp) {
    unsigned char c;
    uint32_t v;
    int need, k;
    if (*i >= n) return 0;
    c = s[*i];
    if (c < 0x80) { *cp = c; (*i)++; return 1; }
    if (c >= 0xC2 && c <= 0xDF)      { need = 1; v = (uint32_t)(c & 0x1F); }
    else if (c >= 0xE0 && c <= 0xEF) { need = 2; v = (uint32_t)(c & 0x0F); }
    else if (c >= 0xF0 && c <= 0xF4) { need = 3; v = (uint32_t)(c & 0x07); }
    else return -1;                   // 0x80-0xC1 / 0xF5-0xFF：单字节不合法
    if (n - *i - 1 < (size_t)need) return -1;   // 截断
    for (k = 1; k <= need; k++) {
        unsigned char cc = s[*i + (size_t)k];
        if ((cc & 0xC0) != 0x80) return -1;
        v = (v << 6) | (uint32_t)(cc & 0x3F);
    }
    if (need == 2 && (v < 0x800 || (v >= 0xD800 && v <= 0xDFFF))) return -1;  // 过长 / 代理
    if (need == 3 && (v < 0x10000 || v > 0x10FFFF)) return -1;                // 过长 / 超范围
    *cp = v;
    *i += (size_t)need + 1;
    return 1;
}

static int font_px_ok(int64_t px) { return px >= FONT_PX_MIN && px <= FONT_PX_MAX; }

static void font_line_metrics(FontSlot* s, float scale,
                              int* ascent_px, int* descent_px, int* gap_px) {
    *ascent_px = (int)((float)s->ascender * scale + 0.5f);
    *descent_px = (int)((float)(-s->descender) * scale + 0.5f);
    *gap_px = (int)((float)s->line_gap * scale + 0.5f);
}

// ---- 一行文本的前进量（font units × scale，含 kern）与缺字数 ----
//   返回 0 成功 / -1 UTF-8 非法（*badpos = 该行内的出错字节位置）。
static int font_line_advance(FontSlot* s, float scale, const unsigned char* p, size_t n,
                             double* adv, int* missing, size_t* badpos) {
    size_t i = 0;
    uint32_t cp = 0;
    int gid = 0, prev_gid = -1, rc;
    *adv = 0.0;
    while ((rc = font_utf8_next(p, n, &i, &cp)) == 1) {
        int advw = 0, lsb = 0, kern = 0;
        gid = stbtt_FindGlyphIndex(&s->info, (int)cp);
        if (gid == 0) (*missing)++;
        stbtt_GetGlyphHMetrics(&s->info, gid, &advw, &lsb);
        if (prev_gid >= 0) {
            kern = stbtt_GetGlyphKernAdvance(&s->info, prev_gid, (int)cp);
            if (kern != 0) *adv += (double)(int)((float)kern * scale + (kern < 0 ? -0.5f : 0.5f));
        }
        *adv += (double)(int)((float)advw * scale + 0.5f);   // 整像素推进（同 FreeType/PIL 默认）
        prev_gid = gid;
    }
    if (rc < 0) { *badpos = i; return -1; }
    return 0;
}

// 内部：按行切分，算 (行数, 最大 advance, 缺字数)。text 非法 UTF-8 ⇒ 返回 Err，否则 PX_NULL 值。
static LXValue font_measure(FontSlot* s, const unsigned char* t, size_t n, int px,
                            int* lines_out, double* adv_out, int* missing_out) {
    float scale = stbtt_ScaleForMappingEmToPixels(&s->info, (float)px);
    size_t start = 0, i, badpos = 0;
    int lines = 0, missing = 0, rc;
    double best = 0.0, adv = 0.0;
    char buf[256];
    LXValue none = {0};
    for (i = 0; i <= n; i++) {
        if (i == n || t[i] == '\n') {
            rc = font_line_advance(s, scale, t + start, i - start, &adv, &missing, &badpos);
            if (rc < 0) {
                snprintf(buf, sizeof buf,
                         "font: 文本不是合法 UTF-8（第 %zu 字节起；本函数不静默替换 U+FFFD）",
                         start + badpos + 1);
                return px_err(px_str(buf));
            }
            lines++;
            if (adv > best) best = adv;
            start = i + 1;
        }
    }
    *lines_out = lines;
    *adv_out = best;
    *missing_out = missing;
    return none;
}

// font_load(data, [index]) → dict | Err
LXValue bi_font_load(LXValue* args, int nargs, void* ctx) {
    FontSlot* s;
    unsigned char* data = NULL;
    unsigned char* copy = NULL;
    size_t len = 0;
    int index = 0, offset = 0, id = 0;
    int64_t i64;
    char buf[256];
    LXValue d;
    (void)ctx;
    if (nargs < 1 || nargs > 2) px_error("R1002: font_load 需要 1-2 个参数: (data, [index])");
    if (args[0].type != PX_STR && args[0].type != PX_BYTES)
        px_error("R1002: font_load 的 data 需要 str|bytes（字体路径或字体字节）");
    if (nargs == 2 && args[1].type != PX_INT)
        px_error("R1002: font_load 的 index 需要 int（.ttc 内序号，.ttf 用 0）");
    if (nargs == 2) {
        i64 = args[1].as.i;
        if (i64 < 0 || i64 > 4095) return px_err(px_str("font: .ttc 序号超出范围（0..4095）"));
        index = (int)i64;
    }
    if (args[0].type == PX_STR) {
        const char* path = px_val_cstr(args[0]);
        data = font_read_file(path, &len);
        if (!data) {
            snprintf(buf, sizeof buf, "font: 无法读取字体文件（不存在 / 无权限 / >64MB）: %s", path);
            return px_err(px_str(buf));
        }
        copy = data;                       // 读盘缓冲本身就是私有副本
        data = NULL;
    } else {
        const unsigned char* src = (const unsigned char*)args[0].as.obj->as.str.data;
        len = (size_t)args[0].as.obj->as.str.len;
        if (!src || len == 0) return px_err(px_str("font: 字体数据为空"));
        if (len > FONT_FILE_MAX) return px_err(px_str("font: 字体数据过大（上限 64MB）"));
        if (len < 12) return px_err(px_str("font: 字体数据过短（不足 sfnt 头 12 字节）"));
        copy = (unsigned char*)malloc(len);
        if (!copy) return px_err(px_str("font: OOM（字体副本分配失败）"));
        memcpy(copy, src, len);
    }
    // ---- sfnt 标签判定：把"不支持"点名，而不是笼统「解析失败」 ----
    if (len >= 4 && copy[0] == 'O' && copy[1] == 'T' && copy[2] == 'T' && copy[3] == 'O') {
        free(copy);
        return px_err(px_str("font: OTF/CFF 轮廓不支持（本运行时只支持 TrueType glyf；"
                             "CFF 需引 FreeType，与静态单文件零依赖口径冲突）"));
    }
    if (len >= 4 && copy[0] == 't' && copy[1] == 't' && copy[2] == 'c' && copy[3] == 'f') {
        offset = stbtt_GetFontOffsetForIndex(copy, index);
        if (offset < 0) {
            free(copy);
            snprintf(buf, sizeof buf, "font: .ttc 序号 %d 不存在（该集合的字体数更少）", index);
            return px_err(px_str(buf));
        }
    } else {
        int ok = (copy[0] == 0 && copy[1] == 1 && copy[2] == 0 && copy[3] == 0) ||
                 (copy[0] == 't' && copy[1] == 'r' && copy[2] == 'u' && copy[3] == 'e');
        if (!ok) {
            snprintf(buf, sizeof buf,
                     "font: 不是 TrueType 字体（sfnt 标签 %02x %02x %02x %02x；"
                     "支持 00010000 / true / ttcf）",
                     copy[0], copy[1], copy[2], copy[3]);
            free(copy);
            return px_err(px_str(buf));
        }
        if (index != 0) {
            free(copy);
            return px_err(px_str("font: 单个 .ttf 没有 .ttc 序号（index 只对 ttcf 集合有意义）"));
        }
    }
    pthread_mutex_lock(&g_font_mu);
    s = font_alloc_slot();
    if (!s) {
        pthread_mutex_unlock(&g_font_mu);
        free(copy);
        return px_err(px_str("font: 句柄槽已满（上限 16，请先 font_close 不用的字体）"));
    }
    if (!stbtt_InitFont(&s->info, copy, offset)) {
        s->used = 0;
        pthread_mutex_unlock(&g_font_mu);
        free(copy);
        return px_err(px_str("font: 字体解析失败（glyf/loca/cmap/head 表缺失或损坏；"
                             "CFF 轮廓字体不支持）"));
    }
    stbtt_GetFontVMetrics(&s->info, &s->ascender, &s->descender, &s->line_gap);
    s->data = copy;
    s->len = len;
    s->index = index;
    s->num_glyphs = s->info.numGlyphs;
    s->upem = 1000;   // head 表 unitsPerEm 在 head+18（uint16）；stbtt 的 head 字段是绝对偏移
    {
        int hd = s->info.head;
        if (hd > 0 && (size_t)hd + 20 <= len) {
            int up = ((int)copy[hd + 18] << 8) | (int)copy[hd + 19];
            if (up > 0) s->upem = up;
        }
    }
    id = (int)(s - g_font_slots) + 1;
    d = px_dict();
    px_root_push_keep(d);
    px_dict_set(d, "ok", px_bool(1));
    px_dict_set(d, "id", px_int(id));
    px_dict_set(d, "index", px_int(s->index));
    px_dict_set(d, "upem", px_int(s->upem));
    px_dict_set(d, "ascent", px_int(s->ascender));
    px_dict_set(d, "descent", px_int(s->descender));
    px_dict_set(d, "line_gap", px_int(s->line_gap));
    px_dict_set(d, "num_glyphs", px_int(s->num_glyphs));
    px_dict_set(d, "bytes", px_int((int64_t)s->len));
    px_root_pop();
    pthread_mutex_unlock(&g_font_mu);
    return d;
}

// font_metrics(id, [px]) → dict | Err
LXValue bi_font_metrics(LXValue* args, int nargs, void* ctx) {
    FontSlot* s;
    LXValue d;
    int64_t id, px = 0;
    (void)ctx;
    if (nargs < 1 || nargs > 2) px_error("R1002: font_metrics 需要 1-2 个参数: (id, [px])");
    if (args[0].type != PX_INT) px_error("R1002: font_metrics 的 id 需要 int");
    if (nargs == 2 && args[1].type != PX_INT) px_error("R1002: font_metrics 的 px 需要 int");
    id = args[0].as.i;
    if (nargs == 2) {
        px = args[1].as.i;
        if (!font_px_ok(px)) return px_err(px_str("font: px 超出范围（1..512）"));
    }
    pthread_mutex_lock(&g_font_mu);
    s = font_slot_at(id);
    if (!s) {
        pthread_mutex_unlock(&g_font_mu);
        return px_err(px_str("font: 句柄无效（未加载 / 已关闭 / 超出 1..16）"));
    }
    d = px_dict();
    px_root_push_keep(d);
    px_dict_set(d, "upem", px_int(s->upem));
    px_dict_set(d, "ascent", px_int(s->ascender));
    px_dict_set(d, "descent", px_int(s->descender));
    px_dict_set(d, "line_gap", px_int(s->line_gap));
    px_dict_set(d, "num_glyphs", px_int(s->num_glyphs));
    if (nargs == 2) {
        float scale = stbtt_ScaleForMappingEmToPixels(&s->info, (float)px);
        int ap, dp, gp;
        font_line_metrics(s, scale, &ap, &dp, &gp);
        px_dict_set(d, "px", px_int(px));
        px_dict_set(d, "ascent_px", px_int(ap));
        px_dict_set(d, "descent_px", px_int(dp));
        px_dict_set(d, "line_gap_px", px_int(gp));
        px_dict_set(d, "line_height_px", px_int(ap + dp + gp));
    }
    px_root_pop();
    pthread_mutex_unlock(&g_font_mu);
    return d;
}

// font_text_size(id, text, px) → dict | Err
LXValue bi_font_text_size(LXValue* args, int nargs, void* ctx) {
    FontSlot* s;
    const unsigned char* t;
    size_t n;
    LXValue d, err;
    int64_t id, px;
    int lines = 0, missing = 0, w = 0, ap = 0, dp = 0, gp = 0, lh;
    double adv = 0.0;
    float scale;
    (void)ctx;
    if (nargs != 3) px_error("R1002: font_text_size 需要 3 个参数: (id, text, px)");
    if (args[0].type != PX_INT) px_error("R1002: font_text_size 的 id 需要 int");
    if (args[1].type != PX_STR) px_error("R1002: font_text_size 的 text 需要 str");
    if (args[2].type != PX_INT) px_error("R1002: font_text_size 的 px 需要 int");
    id = args[0].as.i;
    px = args[2].as.i;
    if (!font_px_ok(px)) return px_err(px_str("font: px 超出范围（1..512）"));
    t = (const unsigned char*)args[1].as.obj->as.str.data;
    n = (size_t)args[1].as.obj->as.str.len;
    pthread_mutex_lock(&g_font_mu);
    s = font_slot_at(id);
    if (!s) {
        pthread_mutex_unlock(&g_font_mu);
        return px_err(px_str("font: 句柄无效（未加载 / 已关闭 / 超出 1..16）"));
    }
    if (n == 0) {
        pthread_mutex_unlock(&g_font_mu);
        d = px_dict();
        px_root_push_keep(d);
        px_dict_set(d, "w", px_int(0));
        px_dict_set(d, "h", px_int(0));
        px_dict_set(d, "advance", px_float(0.0));
        px_dict_set(d, "lines", px_int(0));
        px_dict_set(d, "missing", px_int(0));
        px_dict_set(d, "px", px_int(px));
        px_root_pop();
        return d;
    }
    err = font_measure(s, t, n, (int)px, &lines, &adv, &missing);
    if (err.type != PX_NULL) { pthread_mutex_unlock(&g_font_mu); return err; }
    scale = stbtt_ScaleForMappingEmToPixels(&s->info, (float)px);
    font_line_metrics(s, scale, &ap, &dp, &gp);
    lh = ap + dp + gp;
    w = (int)(adv + 0.5);               // advance 已是整像素之和 ⇒ 取整即精确值
    if (w < 0) w = 0;
    d = px_dict();
    px_root_push_keep(d);
    px_dict_set(d, "w", px_int(w));
    px_dict_set(d, "h", px_int((int64_t)lines * lh));
    px_dict_set(d, "advance", px_float(adv));
    px_dict_set(d, "lines", px_int(lines));
    px_dict_set(d, "missing", px_int(missing));
    px_dict_set(d, "px", px_int(px));
    px_dict_set(d, "ascent_px", px_int(ap));
    px_dict_set(d, "descent_px", px_int(dp));
    px_dict_set(d, "line_height_px", px_int(lh));
    px_root_pop();
    pthread_mutex_unlock(&g_font_mu);
    return d;
}

// font_render(id, text, px, [opts]) → {w,h,pixels,missing,lines,baseline} | Err
LXValue bi_font_render(LXValue* args, int nargs, void* ctx) {
    FontSlot* s;
    const unsigned char* t;
    size_t n, i, start;
    LXValue d, err;
    int64_t id, px, fg = 0xFFFFFF, bg = -1;
    int lines = 0, missing = 0, w = 0, ap = 0, dp = 0, gp = 0, lh, line_no, rc;
    double adv = 0.0;
    int pen_x;
    float scale;
    unsigned char* alpha;
    unsigned char* rgba;
    int64_t total;
    (void)ctx;
    if (nargs < 3 || nargs > 4)
        px_error("R1002: font_render 需要 3-4 个参数: (id, text, px, [opts])");
    if (args[0].type != PX_INT) px_error("R1002: font_render 的 id 需要 int");
    if (args[1].type != PX_STR) px_error("R1002: font_render 的 text 需要 str");
    if (args[2].type != PX_INT) px_error("R1002: font_render 的 px 需要 int");
    if (nargs == 4 && args[3].type != PX_DICT) px_error("R1002: font_render 的 opts 需要 dict");
    id = args[0].as.i;
    px = args[2].as.i;
    if (!font_px_ok(px)) return px_err(px_str("font: px 超出范围（1..512）"));
    if (nargs == 4) {
        LXObject* od = args[3].as.obj;
        int k;
        for (k = 0; k < od->as.dict.len; k++) {
            const char* key = od->as.dict.keys[k];
            LXValue v = od->as.dict.vals[k];
            if (strcmp(key, "color") == 0 || strcmp(key, "bg") == 0) {
                if (v.type != PX_INT) {
                    char b2[96];
                    snprintf(b2, sizeof b2, "font: opts.%s 需要 int（0xRRGGBB）", key);
                    return px_err(px_str(b2));
                }
                if (v.as.i < 0 || v.as.i > 0xFFFFFF) {
                    char b3[96];
                    snprintf(b3, sizeof b3, "font: opts.%s 需要 0x000000..0xFFFFFF", key);
                    return px_err(px_str(b3));
                }
                if (key[1] == 'o') fg = v.as.i;   // "color"
                else bg = v.as.i;                 // "bg"
            } else {
                return px_err(px_str("font: opts 只认 color / bg（0xRRGGBB）"));
            }
        }
    }
    t = (const unsigned char*)args[1].as.obj->as.str.data;
    n = (size_t)args[1].as.obj->as.str.len;
    pthread_mutex_lock(&g_font_mu);
    s = font_slot_at(id);
    if (!s) {
        pthread_mutex_unlock(&g_font_mu);
        return px_err(px_str("font: 句柄无效（未加载 / 已关闭 / 超出 1..16）"));
    }
    if (n == 0) {
        pthread_mutex_unlock(&g_font_mu);
        d = px_dict();
        px_root_push_keep(d);
        px_dict_set(d, "w", px_int(0));
        px_dict_set(d, "h", px_int(0));
        px_dict_set(d, "pixels", px_bytes_len("", 0));
        px_dict_set(d, "missing", px_int(0));
        px_dict_set(d, "lines", px_int(0));
        px_dict_set(d, "baseline", px_int(0));
        px_root_pop();
        return d;
    }
    err = font_measure(s, t, n, (int)px, &lines, &adv, &missing);
    if (err.type != PX_NULL) { pthread_mutex_unlock(&g_font_mu); return err; }
    scale = stbtt_ScaleForMappingEmToPixels(&s->info, (float)px);
    font_line_metrics(s, scale, &ap, &dp, &gp);
    lh = ap + dp + gp;
    if (lh < 1) lh = 1;
    w = (int)(adv + 0.5);
    if (w < 0) w = 0;
    total = (int64_t)w * (int64_t)lh * (int64_t)lines;
    if (w > FONT_SIDE_MAX || (int64_t)lines * lh > FONT_SIDE_MAX || total > FONT_PIXELS_MAX) {
        char b4[224];
        snprintf(b4, sizeof b4,
                 "font: 渲染尺寸过大（%d×%d；上限 边长 %d、总像素 %d）"
                 "——请缩小 px、缩短文本或分行",
                 w, (int)((int64_t)lines * lh), FONT_SIDE_MAX, (int)FONT_PIXELS_MAX);
        pthread_mutex_unlock(&g_font_mu);
        return px_err(px_str(b4));
    }
    alpha = (unsigned char*)calloc((size_t)(total > 0 ? total : 1), 1);
    rgba = (unsigned char*)malloc((size_t)((total > 0 ? total : 1) * 4));
    if (!alpha || !rgba) {
        free(alpha);
        free(rgba);
        pthread_mutex_unlock(&g_font_mu);
        return px_err(px_str("font: OOM（渲染缓冲分配失败）"));
    }
    // ---- 逐行逐码位光栅化（alpha 平面取 max 合成）----
    line_no = 0;
    start = 0;
    for (i = 0; i <= n; i++) {
        if (i == n || t[i] == '\n') {
            size_t j = start;
            uint32_t cp = 0;
            int prev_gid = -1;
            int base_y = ap + line_no * lh;
            pen_x = 0;
            while ((rc = font_utf8_next(t, i, &j, &cp)) == 1) {
                int gid = stbtt_FindGlyphIndex(&s->info, (int)cp);
                int advw = 0, lsb = 0, x0 = 0, y0 = 0, gw = 0, gh = 0, gx, gy, kern = 0;
                int glyph_x = pen_x;
                unsigned char* bmp;
                if (prev_gid >= 0) {
                    kern = stbtt_GetGlyphKernAdvance(&s->info, prev_gid, (int)cp);
                    if (kern != 0)
                        pen_x += (int)((float)kern * scale + (kern < 0 ? -0.5f : 0.5f));
                }
                stbtt_GetGlyphHMetrics(&s->info, gid, &advw, &lsb);
                bmp = stbtt_GetGlyphBitmap(&s->info, scale, scale, gid, &gw, &gh, &x0, &y0);
                if (bmp) {
                    for (gy = 0; gy < gh; gy++) {
                        int dy = base_y + y0 + gy;
                        if (dy < 0 || dy >= lh * lines) continue;
                        for (gx = 0; gx < gw; gx++) {
                            int dx = glyph_x + x0 + gx;
                            unsigned char cov;
                            if (dx < 0 || dx >= w) continue;
                            cov = bmp[(size_t)gy * (size_t)gw + (size_t)gx];
                            if (cov) {
                                unsigned char* cell = alpha + (size_t)dy * (size_t)w + (size_t)dx;
                                if (cov > *cell) *cell = cov;
                            }
                        }
                    }
                    stbtt_FreeBitmap(bmp, NULL);
                }
                pen_x += (int)((float)advw * scale + 0.5f);
                prev_gid = gid;
            }
            line_no++;
            start = i + 1;
        }
    }
    // ---- alpha 平面 → RGBA（bg 缺省 ⇒ 透明底）----
    {
        int64_t k;
        unsigned fr = (unsigned)((fg >> 16) & 0xFF);
        unsigned fgn = (unsigned)((fg >> 8) & 0xFF);
        unsigned fb = (unsigned)(fg & 0xFF);
        unsigned br = bg >= 0 ? (unsigned)((bg >> 16) & 0xFF) : 0;
        unsigned bgn = bg >= 0 ? (unsigned)((bg >> 8) & 0xFF) : 0;
        unsigned bb = bg >= 0 ? (unsigned)(bg & 0xFF) : 0;
        for (k = 0; k < total; k++) {
            unsigned a8 = alpha[k];
            unsigned char* o = rgba + (size_t)k * 4;
            if (bg < 0) {
                o[0] = (unsigned char)fr;
                o[1] = (unsigned char)fgn;
                o[2] = (unsigned char)fb;
                o[3] = (unsigned char)a8;
            } else {
                o[0] = (unsigned char)((br * (255 - a8) + fr * a8 + 127) / 255);
                o[1] = (unsigned char)((bgn * (255 - a8) + fgn * a8 + 127) / 255);
                o[2] = (unsigned char)((bb * (255 - a8) + fb * a8 + 127) / 255);
                o[3] = 255;
            }
        }
    }
    d = px_dict();
    px_root_push_keep(d);
    px_dict_set(d, "w", px_int(w));
    px_dict_set(d, "h", px_int((int64_t)lines * lh));
    px_dict_set(d, "pixels", px_bytes_len(rgba, (int)(total * 4)));
    px_dict_set(d, "missing", px_int(missing));
    px_dict_set(d, "lines", px_int(lines));
    px_dict_set(d, "baseline", px_int(ap));
    px_root_pop();
    free(alpha);
    free(rgba);
    pthread_mutex_unlock(&g_font_mu);
    return d;
}

// font_close(id) → bool（幂等）
LXValue bi_font_close(LXValue* args, int nargs, void* ctx) {
    FontSlot* s;
    int64_t id;
    (void)ctx;
    if (nargs != 1) px_error("R1002: font_close 需要 1 个参数: (id)");
    if (args[0].type != PX_INT) px_error("R1002: font_close 的 id 需要 int");
    id = args[0].as.i;
    pthread_mutex_lock(&g_font_mu);
    s = font_slot_at(id);
    if (!s) {
        pthread_mutex_unlock(&g_font_mu);
        return px_bool(0);
    }
    free(s->data);
    memset(s, 0, sizeof *s);
    pthread_mutex_unlock(&g_font_mu);
    return px_bool(1);
}

#endif // PX_NO_FONT
