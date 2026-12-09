// 普贤 (PuXian) M103-S2d（Issue 30 GAP-IMG）：图片解码 / 等比缩放 / JPEG 编码
// 实现：stb_image v2.30（解码 png/jpeg/webp/bmp/gif 等 → RGBA）+ stb_image_write v1.16
//   （JPEG 编码，质量可配）。api-server avatar.go「解码→>512 等比缩放→JPEG q70 重编码」
//   的头像接口 native 解锁——纯 .px 无法像素级实现（无 DCT/哈夫曼/输入解码）。
//
// 第三方引入记录（规范：来源/版本/许可/sha256 归档，循 tweetnacl 先例）：
//   源码  https://raw.githubusercontent.com/nothings/stb/master/stb_image.h         （public domain / MIT 双许可）
//         https://raw.githubusercontent.com/nothings/stb/master/stb_image_write.h
//   版本  stb_image v2.30 / stb_image_write v1.16（上游头内版本行）
//   sha256（本地未改动，逐字节与上游一致）：
//     stb_image.h        594c2fe35d49488b4382dbfaec8f98366defca819d916ac95becf3e75f4200b3
//     stb_image_write.h  cbd5f0ad7a9cf4468affb36354a1d2338034f2c12473cf1a8e32053cb6914a05
//
// - img_decode(data:bytes|str) → dict{w,h,pixels:bytes(RGBA, w*h*4, 行序自顶向下)}
//     | Err("img: ...")——解码失败/空输入/超限返回可判定 Err；png/jpeg/webp 输入均可。
// - img_scale(pixels:bytes, w:int, h:int, nw:int, nh:int) → bytes(RGBA nw*nh*4)
//     | Err——双线性插值等比缩放（avatar ≤512 用；RGBA 输入输出）。
// - img_encode_jpeg(w:int, h:int, pixels:bytes(RGBA), q:int) → bytes(JPEG) | Err
//     ——RGBA→RGB 后 stbi_write_jpg_to_func 内存缓冲（无文件 IO）；q 1-100 clamp。
//
// M451（951）：图像五内建 —— img_crop / img_flip / img_rotate / img_blend / img_round。
//   纯 .px 逐像素只能走 bytes_get/bytes_set，而 bytes 不可变 + COW（每次 set 整块复制）
//   ⇒ O(N²)：4K 图 13 分钟。本组在 C 层一遍循环 / 行 memcpy 完成，O(N)。
//   见文件末尾各函数的契约注释。
//
// M451（953）：**PSD 输入支持**（删除 STBI_NO_PSD）。边界如实：仅 PSD 版本 1、
//   RGB 色彩模式、8/16 位、3~5 通道（RGB/RGBA）；PSB / CMYK / 灰度 / 索引 / Lab /
//   32 位**不支持**，且遇到这些变体会**点名报错**（img_psd_why），不是含糊的「解码失败」。
#include "runtime.h"

#define STB_IMAGE_IMPLEMENTATION
// 输入面裁剪：只需 png/jpeg/webp（api-server 头像上传场景）；裁余量缩编译体积
#define STBI_NO_PIC
#define STBI_NO_PNM
#define STBI_NO_HDR
#define STBI_NO_TGA
// M451（953）：不再裁掉 PSD —— 保留输入面（stb 的 PSD 只支持 v1 / RGB / 8-16bit，
//   其它变体由 img_psd_why 点名报错）。编译体积增量随 --no-img 裁剪仍可去掉。
#define STBI_NO_PVR
#define STBI_NO_PKM
#include "stb_image.h"

#define STB_IMAGE_WRITE_IMPLEMENTATION
#include "stb_image_write.h"

#include <string.h>
#include <stdlib.h>
#include <stdint.h>
#include <stdio.h>   // M451：PSD 变体点名用 snprintf

// M451（953）：PSD 变体点名（实现在文件末尾；此处前置声明供 bi_img_decode 使用）
static const char* img_psd_why(const unsigned char* d);

// ---- 取 str|bytes 指针与长度（二进制安全；类型错 px_error）----
static const unsigned char* img_bytes(LXValue v, int* len) {
    if (v.type == PX_STR || v.type == PX_BYTES) {
        *len = v.as.obj->as.str.len;
        return (const unsigned char*)v.as.obj->as.str.data;
    }
    px_error("R1002: 期望字符串或 bytes，实际是 %s", px_type_name(v));
    return NULL;
}

// ---- M505（缺陷 1147）：尺寸合法性必须**无溢出**地判 ----
//   修前 `(int64_t)w * h > 100000000LL` 与 `*plen < w*h*4` 都可回绕：
//   2^32×2^32 ≡ 0 (mod 2^64) ⇒ 两道检查全为假 ⇒ 4 字节被当成整幅图（OOB 读 / SIGSEGV）。
static int img_dims_ok(int64_t w, int64_t h) {
    if (w <= 0 || h <= 0) return 0;
    if (w > 100000000LL) return 0;
    if (h > 100000000LL / w) return 0;   // w*h > 1e8（除法判，不做可能溢出的乘法）
    return 1;
}

// img_decode(data) → {w,h,pixels:bytes RGBA} | Err
LXValue bi_img_decode(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    if (nargs != 1) px_error("R1002: img_decode 需要 1 个参数: (data)");
    int dlen = 0;
    const unsigned char* data = img_bytes(args[0], &dlen);
    if (!data || dlen <= 0) return px_err(px_str("img: 空输入"));
    int w = 0, h = 0, ch = 0;
    unsigned char* px = stbi_load_from_memory(data, dlen, &w, &h, &ch, 4);  // 强制 RGBA
    if (!px || w <= 0 || h <= 0) {
        // M451（953）：PSD 变体点名 —— stb 只吃 PSD v1 / RGB / 8-16bit；
        //   其它变体（PSB、CMYK、灰度、索引、Lab、32 位）它只返回失败，
        //   这里把「哪一项不支持」说出来（钉死边界，不许静默出图、也不许含糊）。
        if (dlen >= 26 && data[0] == '8' && data[1] == 'B' && data[2] == 'P' && data[3] == 'S') {
            const char* why = img_psd_why(data);
            if (why) {
                char buf[192];
                snprintf(buf, sizeof buf, "img: PSD 不支持该变体 —— %s", why);
                return px_err(px_str(buf));
            }
        }
        return px_err(px_str("img: 解码失败（非支持图片格式或数据损坏）"));
    }
    if (!img_dims_ok(w, h)) {  // 1 亿像素上限（防御恶意超大图，无溢出）
        stbi_image_free(px);
        return px_err(px_str("img: 图片过大"));
    }
    LXValue d = px_dict();
    px_root_push_keep(d);
    px_dict_set(d, "w", px_int(w));
    px_dict_set(d, "h", px_int(h));
    LXValue pix = px_bytes_len(px, w * h * 4);
    px_dict_set(d, "pixels", pix);
    px_root_pop();
    stbi_image_free(px);
    return d;
}

// ---- 双线性插值 RGBA 缩放 ----
static void img_bilinear(const unsigned char* src, int sw, int sh,
                         unsigned char* dst, int dw, int dh) {
    for (int y = 0; y < dh; y++) {
        float sy = ((float)y + 0.5f) * sh / dh - 0.5f;
        if (sy < 0) sy = 0;
        int y0 = (int)sy;
        if (y0 >= sh - 1) y0 = sh - 1;
        int y1 = y0 + 1 < sh ? y0 + 1 : y0;
        float wy = sy - y0;
        for (int x = 0; x < dw; x++) {
            float sx = ((float)x + 0.5f) * sw / dw - 0.5f;
            if (sx < 0) sx = 0;
            int x0 = (int)sx;
            if (x0 >= sw - 1) x0 = sw - 1;
            int x1 = x0 + 1 < sw ? x0 + 1 : x0;
            float wx = sx - x0;
            const unsigned char* p00 = src + (y0 * sw + x0) * 4;
            const unsigned char* p01 = src + (y0 * sw + x1) * 4;
            const unsigned char* p10 = src + (y1 * sw + x0) * 4;
            const unsigned char* p11 = src + (y1 * sw + x1) * 4;
            unsigned char* o = dst + (y * dw + x) * 4;
            for (int c = 0; c < 4; c++) {
                float top = p00[c] + (p01[c] - p00[c]) * wx;
                float bot = p10[c] + (p11[c] - p10[c]) * wx;
                float v = top + (bot - top) * wy;
                o[c] = (unsigned char)(v + 0.5f);
            }
        }
    }
}

// M129（qg-issue 87 缺陷 39）：**最近邻**缩放 —— Go `image/draw` 风格手写缩放的等价物。
//   背景：Go 侧的缩放实现是
//       for y … { for x … { sx := x * srcW / newW; sy := y * srcH / newH; dst.Set(x,y,img.At(sx,sy)) } }
//   即**整数除法定位 + 最近邻取样**（api-server/avatar.go 的 resizeImage 正是如此）。
//   而 runtime 原有的 img_scale 只有**双线性**，两者在放大/缩小后的像素值不同
//   （例如把 1024×768 缩到 512×384，最近邻是「隔点取样」，双线性是加权平均）
//   ⇒ 移植头像接口时无法复刻 Go 的像素结果，且**没有任何绕过手段**
//   （纯 PuXian 逐像素循环要走 bytes_get/bytes_set，512×512 即百万次原生调用）。
//   故新增本函数，并把 `img_scale` 扩展出可选 opts `{"filter": "nearest"}`。
static void img_nearest(const unsigned char* src, int sw, int sh,
                        unsigned char* dst, int dw, int dh) {
    for (int y = 0; y < dh; y++) {
        int sy = (int)((long long)y * sh / dh);
        if (sy >= sh) sy = sh - 1;
        for (int x = 0; x < dw; x++) {
            int sx = (int)((long long)x * sw / dw);
            if (sx >= sw) sx = sw - 1;
            const unsigned char* p = src + ((long long)sy * sw + sx) * 4;
            unsigned char* o = dst + ((long long)y * dw + x) * 4;
            o[0] = p[0]; o[1] = p[1]; o[2] = p[2]; o[3] = p[3];
        }
    }
}

// img_scale(pixels RGBA, w, h, nw, nh) → bytes RGBA | Err
LXValue bi_img_scale(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    if (nargs != 5 && nargs != 6) px_error("R1002: img_scale 需要 (pixels, w, h, nw, nh[, opts]) 参数");
    // M129（缺陷 39）：可选 opts {"filter": "nearest"|"bilinear"}
    //   缺省 "bilinear"（保持既有行为逐字节不变）；"nearest" = Go 手写缩放的等价物。
    int use_nearest = 0;
    if (nargs == 6) {
        if (args[5].type != PX_DICT) px_error("R1002: img_scale 的 opts 需要 dict");
        LXObject* od = args[5].as.obj;
        for (int i = 0; i < od->as.dict.len; i++) {
            const char* k = od->as.dict.keys[i];
            if (strcmp(k, "filter") != 0) continue;
            const char* f = px_val_cstr(od->as.dict.vals[i]);
            if (f && strcmp(f, "nearest") == 0) use_nearest = 1;
            else if (f && strcmp(f, "bilinear") == 0) use_nearest = 0;
            else return px_err(px_str("img: filter 只支持 nearest/bilinear"));
        }
    }
    int plen = 0;
    const unsigned char* pix = img_bytes(args[0], &plen);
    int64_t w = args[1].as.i, h = args[2].as.i, nw = args[3].as.i, nh = args[4].as.i;
    if (args[1].type != PX_INT || args[2].type != PX_INT ||
        args[3].type != PX_INT || args[4].type != PX_INT)
        px_error("R1002: img_scale 的 w/h/nw/nh 需要 int");
    if (!img_dims_ok(w, h) || nw <= 0 || nh <= 0 || nw > 100000 || nh > 100000)
        return px_err(px_str("img: 非法尺寸"));
    if (!img_dims_ok(nw, nh)) return px_err(px_str("img: 输出过大"));
    if (!pix || (uint64_t)plen < (uint64_t)w * (uint64_t)h * 4u) return px_err(px_str("img: pixels 长度不足 w*h*4"));
    unsigned char* tmp = (unsigned char*)malloc((size_t)(nw * nh * 4));
    if (!tmp) return px_err(px_str("img: OOM"));
    if (use_nearest) img_nearest(pix, (int)w, (int)h, tmp, (int)nw, (int)nh);
    else img_bilinear(pix, (int)w, (int)h, tmp, (int)nw, (int)nh);
    LXValue r = px_bytes_len(tmp, (int)(nw * nh * 4));
    free(tmp);
    return r;
}

// ---- JPEG 内存写缓冲（stbi_write_jpg_to_func 回调收集）----
typedef struct { unsigned char* buf; int len; int cap; int fail; } JpgCtx;
static void jpg_write_fn(void* ctx, void* data, int size) {
    JpgCtx* c = (JpgCtx*)ctx;
    if (c->fail || size < 0) return;
    if (c->len + size > c->cap) {
        int ncap = c->cap ? c->cap * 2 : 65536;
        while (ncap < c->len + size) ncap *= 2;
        unsigned char* nb = (unsigned char*)realloc(c->buf, (size_t)ncap);
        if (!nb) { c->fail = 1; return; }
        c->buf = nb;
        c->cap = ncap;
    }
    memcpy(c->buf + c->len, data, (size_t)size);
    c->len += size;
}

// img_encode_jpeg(w, h, pixels RGBA, q) → bytes(JPEG) | Err
LXValue bi_img_encode_jpeg(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    if (nargs != 4) px_error("R1002: img_encode_jpeg 需要 4 个参数: (w, h, pixels, q)");
    int plen = 0;
    const unsigned char* pix = img_bytes(args[2], &plen);
    int64_t w = args[0].as.i, h = args[1].as.i, q = args[3].as.i;
    if (args[0].type != PX_INT || args[1].type != PX_INT || args[3].type != PX_INT)
        px_error("R1002: img_encode_jpeg 的 w/h/q 需要 int");
    if (!img_dims_ok(w, h))
        return px_err(px_str("img: 非法尺寸"));
    if (q < 1) q = 1;
    if (q > 100) q = 100;
    if (!pix || (uint64_t)plen < (uint64_t)w * (uint64_t)h * 4u) return px_err(px_str("img: pixels 长度不足 w*h*4"));
    // RGBA → RGB（JPEG 无 alpha）
    unsigned char* rgb = (unsigned char*)malloc((size_t)(w * h * 3));
    if (!rgb) return px_err(px_str("img: OOM"));
    for (int64_t i = 0; i < w * h; i++) {
        rgb[i * 3] = pix[i * 4];
        rgb[i * 3 + 1] = pix[i * 4 + 1];
        rgb[i * 3 + 2] = pix[i * 4 + 2];
    }
    JpgCtx jc;
    memset(&jc, 0, sizeof(jc));
    int rc = stbi_write_jpg_to_func(jpg_write_fn, &jc, (int)w, (int)h, 3, rgb, (int)q);
    free(rgb);
    if (rc == 0 || jc.fail || !jc.buf) {
        free(jc.buf);
        return px_err(px_str("img: JPEG 编码失败"));
    }
    LXValue r = px_bytes_len(jc.buf, jc.len);
    free(jc.buf);
    return r;
}

// ── M451 · 951：图像五内建（crop / flip / rotate / blend / round）──────────────
//   为什么要有（docs/EXTERNAL_REQUESTS.md 里晨曦报的头号 P0）：
//     纯 .px 做像素级操作只能走 bytes_get / bytes_set，而 bytes 是**不可变 + COW**
//     （每次 bytes_set 都整块复制）⇒ 逐像素 N 次 × 每次 O(N) 复制 = **O(N²)**：
//     512×512 = 26 万次复制尚可忍，4K 图（8.3M 像素）实测 13 分钟。
//     本组函数在 C 层一次 malloc + 行 memcpy / 单遍循环完成 ⇒ **O(N)**。
//   契约（与 M103 的 img_* 一致）：**不改 bytes 不可变语义** —— 入参只读，
//     返回**新** bytes（调用方自己赋值回去）；「原地写像素」的可变通道单独立项，
//     不混进本组（那会动语言级契约，与本轮的「性能原语」不是一回事）。
//
//   img_crop(pixels, w, h, x, y, cw, ch) → bytes RGBA(cw*ch*4) | Err
//     严格矩形裁剪；**越界即 Err** —— 不做静默裁剪/补边。
//     （静默给出「看起来对」的图，正是缺陷 872 那族「假文档」的同源病害：错得看不出来。）
//   img_flip(pixels, w, h, axis) → bytes RGBA | Err
//     axis "h" = 左右镜像（列反转）；"v" = 上下镜像（行反转）；其它值 Err。
//   img_rotate(pixels, w, h, deg) → dict{w,h,pixels} | Err
//     deg ∈ {90,180,270}，**顺时针**；90/270 交换宽高。
//     其它角度 Err —— 任意角旋转要做插值重采样，「用哪个过滤器」是需要定口径的独立设计，
//     顺手加个最近邻会与 std.png / Go image 对拍口径打架（M451 明确不做）。
//   img_blend(base, w, h, over, ow, oh, x, y) → bytes RGBA | Err
//     source-over 合成：把 over 贴到 base 的 (x,y)。over 超出 base 的部分裁掉，
//     x/y 可为负（贴纸贴到边上）。逐位公式（门里有手算夹具，不是自证）：
//       aS = over.alpha; aD = base.alpha
//       aD2   = (aD * (255 - aS) + 127) / 255
//       outA  = aS + aD2
//       outC  = outA ? (sC*aS + dC*aD2 + outA/2) / outA : 0
//   img_round(pixels, w, h, radius) → bytes RGBA | Err
//     四角圆角 alpha 遮罩：每像素 4×4 = 16 个子采样点判是否在角圆内，
//     alpha = (alpha * 命中数 + 8) / 16。**全整数运算，无浮点无随机** ⇒ 跨平台逐字节一致
//     （浮点覆盖率会在不同 libm 上差一个 LSB，那就是「三轨不一致」的老坑）。
//     radius 上限 clamp 到 min(w,h)/2；radius = 0 ⇒ 原样复制（不报错）。

// ---- M451 小工具：RGBA 入参校验（返回 1=ok / 0=尺寸非法 / 2=长度不足；类型错仍响亮 px_error）----
static int img_rgba_in(LXValue v, int64_t w, int64_t h, const unsigned char** out, int* plen) {
    if (!img_dims_ok(w, h)) return 0;
    const unsigned char* p = img_bytes(v, plen);
    // 已证 w*h ≤ 1e8 ⇒ w*h*4 ≤ 4e8，可用 uint64 安全比较
    if (!p || (uint64_t)*plen < (uint64_t)w * (uint64_t)h * 4u) return 2;
    *out = p;
    return 1;
}

// 尺寸/长度问题的统一 Err（与 img_scale / img_encode_jpeg 同口径：可判定 Err，不抛）
static LXValue img_dims_err(int st) {
    if (st == 0) return px_err(px_str("img: 非法尺寸（w/h 须 >0 且 w*h ≤ 1 亿像素）"));
    return px_err(px_str("img: pixels 长度不足 w*h*4"));
}

// img_crop(pixels, w, h, x, y, cw, ch) → bytes RGBA | Err
LXValue bi_img_crop(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    if (nargs != 7) px_error("R1002: img_crop 需要 7 个参数: (pixels, w, h, x, y, cw, ch)");
    if (args[1].type != PX_INT || args[2].type != PX_INT || args[3].type != PX_INT ||
        args[4].type != PX_INT || args[5].type != PX_INT || args[6].type != PX_INT)
        px_error("R1002: img_crop 的 w/h/x/y/cw/ch 需要 int");
    int64_t w = args[1].as.i, h = args[2].as.i;
    int64_t x = args[3].as.i, y = args[4].as.i;
    int64_t cw = args[5].as.i, ch = args[6].as.i;
    int plen = 0;
    const unsigned char* pix = NULL;
    int st = img_rgba_in(args[0], w, h, &pix, &plen);
    if (st != 1) return img_dims_err(st);
    (void)plen;
    // M505（缺陷 1147）：改成「先校验范围、再减法比较」—— `x + cw` 在 x 近 INT64_MAX 时回绕成负数。
    if (cw <= 0 || ch <= 0 || x < 0 || y < 0 || x >= w || y >= h || cw > w - x || ch > h - y)
        return px_err(px_str("img_crop: 裁剪矩形越界（要求 0≤x, 0≤y, x+cw≤w, y+ch≤h；本函数不做静默裁剪）"));
    size_t row = (size_t)cw * 4;
    unsigned char* dst = (unsigned char*)malloc((size_t)ch * row);
    if (!dst) return px_err(px_str("img: OOM"));
    for (int64_t r = 0; r < ch; r++)
        memcpy(dst + (size_t)r * row, pix + (((size_t)(y + r) * (size_t)w + (size_t)x) * 4), row);
    LXValue out = px_bytes_len(dst, (int)((size_t)ch * row));
    free(dst);
    return out;
}

// img_flip(pixels, w, h, axis) → bytes RGBA | Err
LXValue bi_img_flip(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    if (nargs != 4) px_error("R1002: img_flip 需要 4 个参数: (pixels, w, h, axis)");
    if (args[1].type != PX_INT || args[2].type != PX_INT)
        px_error("R1002: img_flip 的 w/h 需要 int");
    if (args[3].type != PX_STR)
        px_error("R1002: img_flip 的 axis 需要字符串（\"h\" 或 \"v\"）");
    int64_t w = args[1].as.i, h = args[2].as.i;
    int plen = 0;
    const unsigned char* pix = NULL;
    int st = img_rgba_in(args[0], w, h, &pix, &plen);
    if (st != 1) return img_dims_err(st);
    const char* ax = px_val_cstr(args[3]);
    if (!ax) px_error("R1002: img_flip 的 axis 需要字符串 \"h\" 或 \"v\"");
    int horiz;
    if (strcmp(ax, "h") == 0) horiz = 1;
    else if (strcmp(ax, "v") == 0) horiz = 0;
    else return px_err(px_str("img_flip: axis 只支持 \"h\"（左右镜像）或 \"v\"（上下镜像）"));
    unsigned char* dst = (unsigned char*)malloc((size_t)(w * h * 4));
    if (!dst) return px_err(px_str("img: OOM"));
    if (horiz) {
        for (int64_t r = 0; r < h; r++) {
            const unsigned char* srow = pix + (size_t)(r * w) * 4;
            unsigned char* drow = dst + (size_t)(r * w) * 4;
            for (int64_t xx = 0; xx < w; xx++)
                memcpy(drow + (size_t)xx * 4, srow + (size_t)(w - 1 - xx) * 4, 4);
        }
    } else {
        size_t row = (size_t)w * 4;
        for (int64_t r = 0; r < h; r++)
            memcpy(dst + (size_t)r * row, pix + (size_t)(h - 1 - r) * row, row);
    }
    LXValue out = px_bytes_len(dst, (int)(w * h * 4));
    free(dst);
    return out;
}

// img_rotate(pixels, w, h, deg) → dict{w,h,pixels} | Err   顺时针 90/180/270
LXValue bi_img_rotate(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    if (nargs != 4) px_error("R1002: img_rotate 需要 4 个参数: (pixels, w, h, deg)");
    if (args[1].type != PX_INT || args[2].type != PX_INT || args[3].type != PX_INT)
        px_error("R1002: img_rotate 的 w/h/deg 需要 int");
    int64_t w = args[1].as.i, h = args[2].as.i, deg = args[3].as.i;
    int plen = 0;
    const unsigned char* pix = NULL;
    int st = img_rgba_in(args[0], w, h, &pix, &plen);
    if (st != 1) return img_dims_err(st);
    (void)plen;
    if (deg != 90 && deg != 180 && deg != 270)
        return px_err(px_str("img_rotate: deg 只支持 90/180/270（任意角需要插值重采样，本函数不做）"));
    int64_t nw = (deg == 180) ? w : h;
    int64_t nh = (deg == 180) ? h : w;
    unsigned char* dst = (unsigned char*)malloc((size_t)(nw * nh * 4));
    if (!dst) return px_err(px_str("img: OOM"));
    for (int64_t y = 0; y < h; y++) {
        for (int64_t x = 0; x < w; x++) {
            const unsigned char* s = pix + (size_t)(y * w + x) * 4;
            int64_t dx, dy;
            if (deg == 90) { dx = h - 1 - y; dy = x; }
            else if (deg == 180) { dx = w - 1 - x; dy = h - 1 - y; }
            else { dx = y; dy = w - 1 - x; }
            memcpy(dst + (size_t)(dy * nw + dx) * 4, s, 4);
        }
    }
    LXValue d = px_dict();
    px_root_push_keep(d);
    px_dict_set(d, "w", px_int(nw));
    px_dict_set(d, "h", px_int(nh));
    LXValue pb = px_bytes_len(dst, (int)(nw * nh * 4));
    px_dict_set(d, "pixels", pb);
    px_root_pop();
    free(dst);
    return d;
}

// img_blend(base, w, h, over, ow, oh, x, y) → bytes RGBA | Err   source-over
LXValue bi_img_blend(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    if (nargs != 8) px_error("R1002: img_blend 需要 8 个参数: (base, w, h, over, ow, oh, x, y)");
    if (args[1].type != PX_INT || args[2].type != PX_INT || args[4].type != PX_INT ||
        args[5].type != PX_INT || args[6].type != PX_INT || args[7].type != PX_INT)
        px_error("R1002: img_blend 的 w/h/ow/oh/x/y 需要 int");
    int64_t w = args[1].as.i, h = args[2].as.i;
    int64_t ow = args[4].as.i, oh = args[5].as.i;
    int64_t ox = args[6].as.i, oy = args[7].as.i;
    int blen = 0, olen = 0;
    const unsigned char* base = NULL;
    const unsigned char* over = NULL;
    int st = img_rgba_in(args[0], w, h, &base, &blen);
    if (st != 1) return img_dims_err(st);
    st = img_rgba_in(args[3], ow, oh, &over, &olen);
    if (st != 1) return img_dims_err(st);
    (void)blen; (void)olen;
    size_t sz = (size_t)(w * h * 4);
    unsigned char* dst = (unsigned char*)malloc(sz);
    if (!dst) return px_err(px_str("img: OOM"));
    memcpy(dst, base, sz);
    for (int64_t sy = 0; sy < oh; sy++) {
        int64_t dy = oy + sy;
        if (dy < 0 || dy >= h) continue;
        for (int64_t sx = 0; sx < ow; sx++) {
            int64_t dx = ox + sx;
            if (dx < 0 || dx >= w) continue;
            const unsigned char* s = over + (size_t)(sy * ow + sx) * 4;
            unsigned char* d = dst + (size_t)(dy * w + dx) * 4;
            int aS = s[3];
            if (aS == 0) continue;                       // 全透明：不改变底色
            if (aS == 255) {                             // 全不透明：直取（避开除零与舍入）
                d[0] = s[0]; d[1] = s[1]; d[2] = s[2]; d[3] = 255;
                continue;
            }
            int aD = d[3];
            int aD2 = (aD * (255 - aS) + 127) / 255;
            int outA = aS + aD2;
            if (outA == 0) { d[0] = 0; d[1] = 0; d[2] = 0; d[3] = 0; continue; }
            for (int c = 0; c < 3; c++)
                d[c] = (unsigned char)((s[c] * aS + d[c] * aD2 + outA / 2) / outA);
            d[3] = (unsigned char)outA;
        }
    }
    LXValue out = px_bytes_len(dst, (int)sz);
    free(dst);
    return out;
}

// img_round(pixels, w, h, radius) → bytes RGBA | Err   四角圆角（4×4 超采样，纯整数）
LXValue bi_img_round(LXValue* args, int nargs, void* ctx) {
    (void)ctx;
    if (nargs != 4) px_error("R1002: img_round 需要 4 个参数: (pixels, w, h, radius)");
    if (args[1].type != PX_INT || args[2].type != PX_INT || args[3].type != PX_INT)
        px_error("R1002: img_round 的 w/h/radius 需要 int");
    int64_t w = args[1].as.i, h = args[2].as.i, r = args[3].as.i;
    int plen = 0;
    const unsigned char* pix = NULL;
    int st = img_rgba_in(args[0], w, h, &pix, &plen);
    if (st != 1) return img_dims_err(st);
    if (r < 0) return px_err(px_str("img_round: radius 不能为负"));
    size_t sz = (size_t)(w * h * 4);
    unsigned char* dst = (unsigned char*)malloc(sz);
    if (!dst) return px_err(px_str("img: OOM"));
    memcpy(dst, pix, sz);
    if (r > 0) {
        int64_t maxr = (w < h ? w : h) / 2;
        if (r > maxr) r = maxr;
        int64_t R8 = r * 8;
        for (int64_t y = 0; y < h; y++) {
            for (int64_t x = 0; x < w; x++) {
                int64_t cx, cy;
                if (x < r && y < r) { cx = R8; cy = R8; }
                else if (x >= w - r && y < r) { cx = (w - r) * 8; cy = R8; }
                else if (x < r && y >= h - r) { cx = R8; cy = (h - r) * 8; }
                else if (x >= w - r && y >= h - r) { cx = (w - r) * 8; cy = (h - r) * 8; }
                else continue;
                int inside = 0;
                for (int j = 0; j < 4; j++) {
                    int64_t Y8 = y * 8 + 2 * j + 1;
                    int64_t dyc = Y8 - cy;
                    for (int i = 0; i < 4; i++) {
                        int64_t X8 = x * 8 + 2 * i + 1;
                        int64_t dxc = X8 - cx;
                        if (dxc * dxc + dyc * dyc <= R8 * R8) inside++;
                    }
                }
                if (inside < 16) {
                    unsigned char* p = dst + (size_t)(y * w + x) * 4;
                    p[3] = (unsigned char)(((int)p[3] * inside + 8) / 16);
                }
            }
        }
    }
    LXValue out = px_bytes_len(dst, (int)sz);
    free(dst);
    return out;
}

// ── M451 · 953：PSD 变体点名（stb 只吃 RGB 8/16bit 的 PSD v1）──────────────
//   删掉 STBI_NO_PSD 之后 stb 能吃 PSD，但**只吃一种**；其它变体它返回失败，
//   调用方只看到「解码失败」四个字 —— 用户不知道该改什么。
//   本函数读 8BPS 头把「哪一项不支持」说出来（不许静默出图，也不许含糊报错）。
//   调用前提：dlen ≥ 26 且前 4 字节 == "8BPS"。
static const char* img_psd_why(const unsigned char* d) {
    int ver = (d[4] << 8) | d[5];
    if (ver != 1) return "PSB（大文档，版本 2）不支持：仅支持 PSD 版本 1";
    int ch = (d[12] << 8) | d[13];
    if (ch < 3 || ch > 5) return "通道数不在 3~5（仅 RGB/RGBA）";
    int depth = (d[22] << 8) | d[23];
    if (depth != 8 && depth != 16) return "色彩深度不是 8/16 位";
    int mode = (d[24] << 8) | d[25];
    if (mode != 3) return "色彩模式不是 RGB（CMYK/灰度/索引/Lab/双色调不支持）";
    return NULL;
}
