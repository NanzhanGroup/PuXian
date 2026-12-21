/* 普贤 (PuXian) C 运行时 — HTTP/2 最小服务端（M35）
 * h2c Upgrade + prior knowledge + HPACK（静态表 + 字面量 + Huffman）+ 帧层
 * 与解释器 h2.rs 双模式一致：SETTINGS/PING/HEADERS/DATA/WINDOW_UPDATE/RST_STREAM/GOAWAY
 * 响应：单流 GET → HEADERS(:status 200 + content-type + content-length) + DATA
 */
#define _GNU_SOURCE
#include "runtime.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <time.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <strings.h>

/* RFC 7541 附录 B Huffman 表 (code, len) */
static const unsigned int HPACK_HUFFMAN[257][2] = {
    {0x1ff8u, 13u}, /* 0 */
    {0x7fffd8u, 23u}, /* 1 */
    {0xfffffe2u, 28u}, /* 2 */
    {0xfffffe3u, 28u}, /* 3 */
    {0xfffffe4u, 28u}, /* 4 */
    {0xfffffe5u, 28u}, /* 5 */
    {0xfffffe6u, 28u}, /* 6 */
    {0xfffffe7u, 28u}, /* 7 */
    {0xfffffe8u, 28u}, /* 8 */
    {0xffffeau, 24u}, /* 9 */
    {0x3ffffffcu, 30u}, /* 10 */
    {0xfffffe9u, 28u}, /* 11 */
    {0xfffffeau, 28u}, /* 12 */
    {0x3ffffffdu, 30u}, /* 13 */
    {0xfffffebu, 28u}, /* 14 */
    {0xfffffecu, 28u}, /* 15 */
    {0xfffffedu, 28u}, /* 16 */
    {0xfffffeeu, 28u}, /* 17 */
    {0xfffffefu, 28u}, /* 18 */
    {0xffffff0u, 28u}, /* 19 */
    {0xffffff1u, 28u}, /* 20 */
    {0xffffff2u, 28u}, /* 21 */
    {0x3ffffffeu, 30u}, /* 22 */
    {0xffffff3u, 28u}, /* 23 */
    {0xffffff4u, 28u}, /* 24 */
    {0xffffff5u, 28u}, /* 25 */
    {0xffffff6u, 28u}, /* 26 */
    {0xffffff7u, 28u}, /* 27 */
    {0xffffff8u, 28u}, /* 28 */
    {0xffffff9u, 28u}, /* 29 */
    {0xffffffau, 28u}, /* 30 */
    {0xffffffbu, 28u}, /* 31 */
    {0x14u, 6u}, /* 32 */
    {0x3f8u, 10u}, /* 33 */
    {0x3f9u, 10u}, /* 34 */
    {0xffau, 12u}, /* 35 */
    {0x1ff9u, 13u}, /* 36 */
    {0x15u, 6u}, /* 37 */
    {0xf8u, 8u}, /* 38 */
    {0x7fau, 11u}, /* 39 */
    {0x3fau, 10u}, /* 40 */
    {0x3fbu, 10u}, /* 41 */
    {0xf9u, 8u}, /* 42 */
    {0x7fbu, 11u}, /* 43 */
    {0xfau, 8u}, /* 44 */
    {0x16u, 6u}, /* 45 */
    {0x17u, 6u}, /* 46 */
    {0x18u, 6u}, /* 47 */
    {0x0u, 5u}, /* 48 */
    {0x1u, 5u}, /* 49 */
    {0x2u, 5u}, /* 50 */
    {0x19u, 6u}, /* 51 */
    {0x1au, 6u}, /* 52 */
    {0x1bu, 6u}, /* 53 */
    {0x1cu, 6u}, /* 54 */
    {0x1du, 6u}, /* 55 */
    {0x1eu, 6u}, /* 56 */
    {0x1fu, 6u}, /* 57 */
    {0x5cu, 7u}, /* 58 */
    {0xfbu, 8u}, /* 59 */
    {0x7ffcu, 15u}, /* 60 */
    {0x20u, 6u}, /* 61 */
    {0xffbu, 12u}, /* 62 */
    {0x3fcu, 10u}, /* 63 */
    {0x1ffau, 13u}, /* 64 */
    {0x21u, 6u}, /* 65 */
    {0x5du, 7u}, /* 66 */
    {0x5eu, 7u}, /* 67 */
    {0x5fu, 7u}, /* 68 */
    {0x60u, 7u}, /* 69 */
    {0x61u, 7u}, /* 70 */
    {0x62u, 7u}, /* 71 */
    {0x63u, 7u}, /* 72 */
    {0x64u, 7u}, /* 73 */
    {0x65u, 7u}, /* 74 */
    {0x66u, 7u}, /* 75 */
    {0x67u, 7u}, /* 76 */
    {0x68u, 7u}, /* 77 */
    {0x69u, 7u}, /* 78 */
    {0x6au, 7u}, /* 79 */
    {0x6bu, 7u}, /* 80 */
    {0x6cu, 7u}, /* 81 */
    {0x6du, 7u}, /* 82 */
    {0x6eu, 7u}, /* 83 */
    {0x6fu, 7u}, /* 84 */
    {0x70u, 7u}, /* 85 */
    {0x71u, 7u}, /* 86 */
    {0x72u, 7u}, /* 87 */
    {0xfcu, 8u}, /* 88 */
    {0x73u, 7u}, /* 89 */
    {0xfdu, 8u}, /* 90 */
    {0x1ffbu, 13u}, /* 91 */
    {0x7fff0u, 19u}, /* 92 */
    {0x1ffcu, 13u}, /* 93 */
    {0x3ffcu, 14u}, /* 94 */
    {0x22u, 6u}, /* 95 */
    {0x7ffdu, 15u}, /* 96 */
    {0x3u, 5u}, /* 97 */
    {0x23u, 6u}, /* 98 */
    {0x4u, 5u}, /* 99 */
    {0x24u, 6u}, /* 100 */
    {0x5u, 5u}, /* 101 */
    {0x25u, 6u}, /* 102 */
    {0x26u, 6u}, /* 103 */
    {0x27u, 6u}, /* 104 */
    {0x6u, 5u}, /* 105 */
    {0x74u, 7u}, /* 106 */
    {0x75u, 7u}, /* 107 */
    {0x28u, 6u}, /* 108 */
    {0x29u, 6u}, /* 109 */
    {0x2au, 6u}, /* 110 */
    {0x7u, 5u}, /* 111 */
    {0x2bu, 6u}, /* 112 */
    {0x76u, 7u}, /* 113 */
    {0x2cu, 6u}, /* 114 */
    {0x8u, 5u}, /* 115 */
    {0x9u, 5u}, /* 116 */
    {0x2du, 6u}, /* 117 */
    {0x77u, 7u}, /* 118 */
    {0x78u, 7u}, /* 119 */
    {0x79u, 7u}, /* 120 */
    {0x7au, 7u}, /* 121 */
    {0x7bu, 7u}, /* 122 */
    {0x7ffeu, 15u}, /* 123 */
    {0x7fcu, 11u}, /* 124 */
    {0x3ffdu, 14u}, /* 125 */
    {0x1ffdu, 13u}, /* 126 */
    {0xffffffcu, 28u}, /* 127 */
    {0xfffe6u, 20u}, /* 128 */
    {0x3fffd2u, 22u}, /* 129 */
    {0xfffe7u, 20u}, /* 130 */
    {0xfffe8u, 20u}, /* 131 */
    {0x3fffd3u, 22u}, /* 132 */
    {0x3fffd4u, 22u}, /* 133 */
    {0x3fffd5u, 22u}, /* 134 */
    {0x7fffd9u, 23u}, /* 135 */
    {0x3fffd6u, 22u}, /* 136 */
    {0x7fffdau, 23u}, /* 137 */
    {0x7fffdbu, 23u}, /* 138 */
    {0x7fffdcu, 23u}, /* 139 */
    {0x7fffddu, 23u}, /* 140 */
    {0x7fffdeu, 23u}, /* 141 */
    {0xffffebu, 24u}, /* 142 */
    {0x7fffdfu, 23u}, /* 143 */
    {0xffffecu, 24u}, /* 144 */
    {0xffffedu, 24u}, /* 145 */
    {0x3fffd7u, 22u}, /* 146 */
    {0x7fffe0u, 23u}, /* 147 */
    {0xffffeeu, 24u}, /* 148 */
    {0x7fffe1u, 23u}, /* 149 */
    {0x7fffe2u, 23u}, /* 150 */
    {0x7fffe3u, 23u}, /* 151 */
    {0x7fffe4u, 23u}, /* 152 */
    {0x1fffdcu, 21u}, /* 153 */
    {0x3fffd8u, 22u}, /* 154 */
    {0x7fffe5u, 23u}, /* 155 */
    {0x3fffd9u, 22u}, /* 156 */
    {0x7fffe6u, 23u}, /* 157 */
    {0x7fffe7u, 23u}, /* 158 */
    {0xffffefu, 24u}, /* 159 */
    {0x3fffdau, 22u}, /* 160 */
    {0x1fffddu, 21u}, /* 161 */
    {0xfffe9u, 20u}, /* 162 */
    {0x3fffdbu, 22u}, /* 163 */
    {0x3fffdcu, 22u}, /* 164 */
    {0x7fffe8u, 23u}, /* 165 */
    {0x7fffe9u, 23u}, /* 166 */
    {0x1fffdeu, 21u}, /* 167 */
    {0x7fffeau, 23u}, /* 168 */
    {0x3fffddu, 22u}, /* 169 */
    {0x3fffdeu, 22u}, /* 170 */
    {0xfffff0u, 24u}, /* 171 */
    {0x1fffdfu, 21u}, /* 172 */
    {0x3fffdfu, 22u}, /* 173 */
    {0x7fffebu, 23u}, /* 174 */
    {0x7fffecu, 23u}, /* 175 */
    {0x1fffe0u, 21u}, /* 176 */
    {0x1fffe1u, 21u}, /* 177 */
    {0x3fffe0u, 22u}, /* 178 */
    {0x1fffe2u, 21u}, /* 179 */
    {0x7fffedu, 23u}, /* 180 */
    {0x3fffe1u, 22u}, /* 181 */
    {0x7fffeeu, 23u}, /* 182 */
    {0x7fffefu, 23u}, /* 183 */
    {0xfffeau, 20u}, /* 184 */
    {0x3fffe2u, 22u}, /* 185 */
    {0x3fffe3u, 22u}, /* 186 */
    {0x3fffe4u, 22u}, /* 187 */
    {0x7ffff0u, 23u}, /* 188 */
    {0x3fffe5u, 22u}, /* 189 */
    {0x3fffe6u, 22u}, /* 190 */
    {0x7ffff1u, 23u}, /* 191 */
    {0x3ffffe0u, 26u}, /* 192 */
    {0x3ffffe1u, 26u}, /* 193 */
    {0xfffebu, 20u}, /* 194 */
    {0x7fff1u, 19u}, /* 195 */
    {0x3fffe7u, 22u}, /* 196 */
    {0x7ffff2u, 23u}, /* 197 */
    {0x3fffe8u, 22u}, /* 198 */
    {0x1ffffecu, 25u}, /* 199 */
    {0x3ffffe2u, 26u}, /* 200 */
    {0x3ffffe3u, 26u}, /* 201 */
    {0x3ffffe4u, 26u}, /* 202 */
    {0x7ffffdeu, 27u}, /* 203 */
    {0x7ffffdfu, 27u}, /* 204 */
    {0x3ffffe5u, 26u}, /* 205 */
    {0xfffff1u, 24u}, /* 206 */
    {0x1ffffedu, 25u}, /* 207 */
    {0x7fff2u, 19u}, /* 208 */
    {0x1fffe3u, 21u}, /* 209 */
    {0x3ffffe6u, 26u}, /* 210 */
    {0x7ffffe0u, 27u}, /* 211 */
    {0x7ffffe1u, 27u}, /* 212 */
    {0x3ffffe7u, 26u}, /* 213 */
    {0x7ffffe2u, 27u}, /* 214 */
    {0xfffff2u, 24u}, /* 215 */
    {0x1fffe4u, 21u}, /* 216 */
    {0x1fffe5u, 21u}, /* 217 */
    {0x3ffffe8u, 26u}, /* 218 */
    {0x3ffffe9u, 26u}, /* 219 */
    {0xffffffdu, 28u}, /* 220 */
    {0x7ffffe3u, 27u}, /* 221 */
    {0x7ffffe4u, 27u}, /* 222 */
    {0x7ffffe5u, 27u}, /* 223 */
    {0xfffecu, 20u}, /* 224 */
    {0xfffff3u, 24u}, /* 225 */
    {0xfffedu, 20u}, /* 226 */
    {0x1fffe6u, 21u}, /* 227 */
    {0x3fffe9u, 22u}, /* 228 */
    {0x1fffe7u, 21u}, /* 229 */
    {0x1fffe8u, 21u}, /* 230 */
    {0x7ffff3u, 23u}, /* 231 */
    {0x3fffeau, 22u}, /* 232 */
    {0x3fffebu, 22u}, /* 233 */
    {0x1ffffeeu, 25u}, /* 234 */
    {0x1ffffefu, 25u}, /* 235 */
    {0xfffff4u, 24u}, /* 236 */
    {0xfffff5u, 24u}, /* 237 */
    {0x3ffffeau, 26u}, /* 238 */
    {0x7ffff4u, 23u}, /* 239 */
    {0x3ffffebu, 26u}, /* 240 */
    {0x7ffffe6u, 27u}, /* 241 */
    {0x3ffffecu, 26u}, /* 242 */
    {0x3ffffedu, 26u}, /* 243 */
    {0x7ffffe7u, 27u}, /* 244 */
    {0x7ffffe8u, 27u}, /* 245 */
    {0x7ffffe9u, 27u}, /* 246 */
    {0x7ffffeau, 27u}, /* 247 */
    {0x7ffffebu, 27u}, /* 248 */
    {0xffffffeu, 28u}, /* 249 */
    {0x7ffffecu, 27u}, /* 250 */
    {0x7ffffedu, 27u}, /* 251 */
    {0x7ffffeeu, 27u}, /* 252 */
    {0x7ffffefu, 27u}, /* 253 */
    {0x7fffff0u, 27u}, /* 254 */
    {0x3ffffeeu, 26u}, /* 255 */
    {0x3fffffffu, 30u}, /* 256 */
};

/* RFC 7541 附录 A 静态表 (name, value) */
static const char* HPACK_STATIC[61][2] = {
    {":authority", ""},
    {":method", "GET"},
    {":method", "POST"},
    {":path", "/"},
    {":path", "/index.html"},
    {":scheme", "http"},
    {":scheme", "https"},
    {":status", "200"},
    {":status", "204"},
    {":status", "206"},
    {":status", "304"},
    {":status", "400"},
    {":status", "404"},
    {":status", "500"},
    {"accept-charset", ""},
    {"accept-encoding", "gzip, deflate"},
    {"accept-language", ""},
    {"accept-ranges", ""},
    {"accept", ""},
    {"access-control-allow-origin", ""},
    {"age", ""},
    {"allow", ""},
    {"authorization", ""},
    {"cache-control", ""},
    {"content-disposition", ""},
    {"content-encoding", ""},
    {"content-language", ""},
    {"content-length", ""},
    {"content-location", ""},
    {"content-range", ""},
    {"content-type", ""},
    {"cookie", ""},
    {"date", ""},
    {"etag", ""},
    {"expect", ""},
    {"expires", ""},
    {"from", ""},
    {"host", ""},
    {"if-match", ""},
    {"if-modified-since", ""},
    {"if-none-match", ""},
    {"if-range", ""},
    {"if-unmodified-since", ""},
    {"last-modified", ""},
    {"link", ""},
    {"location", ""},
    {"max-forwards", ""},
    {"proxy-authenticate", ""},
    {"proxy-authorization", ""},
    {"range", ""},
    {"referer", ""},
    {"refresh", ""},
    {"retry-after", ""},
    {"server", ""},
    {"set-cookie", ""},
    {"strict-transport-security", ""},
    {"transfer-encoding", ""},
    {"user-agent", ""},
    {"vary", ""},
    {"via", ""},
    {"www-authenticate", ""},
};


// ==================== HPACK 解码 ====================

// Huffman 解码（RFC 7541 附录 B）：bit 流 → 字节；EOS(256) 提前结束
static int h2_huffman_decode(const unsigned char* bits, int blen, unsigned char* out, int outcap, int* outlen) {
    unsigned int code = 0;
    int n = 0;
    int o = 0;
    for (int bi = 0; bi < blen; bi++) {
        for (int i = 7; i >= 0; i--) {
            code = (code << 1) | ((bits[bi] >> i) & 1);
            n++;
            // 线性查表
            int found = -1;
            for (int sym = 0; sym < 257; sym++) {
                if ((int)HPACK_HUFFMAN[sym][1] == n && HPACK_HUFFMAN[sym][0] == code) {
                    found = sym;
                    break;
                }
            }
            if (found >= 0) {
                if (found == 256) { *outlen = o; return 0; } // EOS
                if (o >= outcap) return -1;
                out[o++] = (unsigned char)found;
                code = 0;
                n = 0;
            }
        }
    }
    *outlen = o;
    return 0;
}

// 读 HPACK 字符串（首字节高 1 位 H=Huffman，低 7 位长度；全 1 扩展）→ 写入 out（动态分配）
static int h2_hpack_str(const unsigned char* data, int dlen, int* pos, char** out) {
    if (*pos >= dlen) return -1;
    unsigned char b = data[(*pos)++];
    int huff = (b & 0x80) != 0;
    int len = b & 0x7f;
    if (len == 127) {
        int shift = 0;
        for (;;) {
            if (*pos >= dlen) return -1;
            unsigned char c = data[(*pos)++];
            if (shift > 21) return -1;
            len += (c & 0x7f) << shift;
            shift += 7;
            if ((c & 0x80) == 0) break;
        }
    }
    if (*pos + len > dlen) return -1;
    if (huff) {
        unsigned char* dec = malloc((size_t)len * 2 + 1);
        int olen = 0;
        if (!dec) return -1;
        if (h2_huffman_decode(data + *pos, len, dec, len * 2 + 1, &olen) != 0) { free(dec); return -1; }
        dec[olen] = 0;
        *out = (char*)dec;
        *pos += len;
        return olen;
    }
    char* s = malloc((size_t)len + 1);
    if (!s) return -1;
    memcpy(s, data + *pos, (size_t)len);
    s[len] = 0;
    *out = s;
    *pos += len;
    return len;
}

// HPACK 整数（RFC 7541 §5.1）：*pos 指向首字节；取低 bits 位作前缀，满则续读
static int h2_hpack_int(const unsigned char* data, int dlen, int* pos, int bits, int* out) {
    if (*pos >= dlen) return -1;
    unsigned char b = data[(*pos)++];
    int maxv = (1 << bits) - 1;
    int v = b & maxv;
    if (v < maxv) { *out = v; return 0; }
    int shift = 0;
    for (;;) {
        if (*pos >= dlen) return -1;
        unsigned char c = data[(*pos)++];
        if (shift > 21) return -1;
        v += (c & 0x7f) << shift;
        shift += 7;
        if ((c & 0x80) == 0) break;
    }
    *out = v;
    return 0;
}

// ==================== M521（缺陷 1234）HPACK 动态表（RFC 7541 §2.3.2 / §4） ====================
// 修前只认静态表 1..61：idx > 61 ⇒ -1；0x40 字面量增量索引不入表；0x20 大小更新只跨字节。
// 真客户端（curl/nghttp2、Go net/http）第 1 个请求之后把 :authority / user-agent 等入表，
// 第 2 个请求引用 ≥62 索引 ⇒ 解码 -1 ⇒ 帧循环 quit ⇒ 断连（「一连接一请求」）。
// 以下：连接级动态表（新条目插表头 = 动态索引 62；超容按 FIFO 逐旧驱逐；0x20 真改上限）。
#define H2_HPACK_MAX_ENTRIES 128
#define H2_HPACK_TABLE_LIMIT 4096

typedef struct {
    char* name;
    char* value;
    int size;        // len(name) + len(value) + 32（RFC 7541 §4.1）
} H2HpackEntry;

typedef struct {
    H2HpackEntry e[H2_HPACK_MAX_ENTRIES];
    int len;         // e[0] = 最新（动态索引 62）
    long size;       // 当前字节数
    long max;        // 当前上限（0x20 可改；默认/上限 = limit）
    long limit;      // 我们在 SETTINGS_HEADER_TABLE_SIZE 声明的值
} H2HpackDyn;

static void h2_hpack_dyn_clear(H2HpackDyn* d) {
    if (!d) return;
    for (int i = 0; i < d->len; i++) {
        free(d->e[i].name); free(d->e[i].value);
        d->e[i].name = NULL; d->e[i].value = NULL; d->e[i].size = 0;
    }
    d->len = 0;
    d->size = 0;
}
static void h2_hpack_dyn_evict_oldest(H2HpackDyn* d) {
    if (!d || d->len <= 0) return;
    int i = d->len - 1;
    d->size -= d->e[i].size;
    free(d->e[i].name); free(d->e[i].value);
    d->e[i].name = NULL; d->e[i].value = NULL; d->e[i].size = 0;
    d->len--;
}
static void h2_hpack_dyn_trim(H2HpackDyn* d) {
    while (d && d->len > 0 && d->size > d->max) h2_hpack_dyn_evict_oldest(d);
}
static void h2_hpack_dyn_insert(H2HpackDyn* d, const char* name, const char* value) {
    if (!d) return;
    long esz = (long)strlen(name) + (long)strlen(value) + 32;
    if (esz > d->max) { h2_hpack_dyn_clear(d); return; }   // RFC 7541 §4.4：超上限 ⇒ 清空整表，不入表
    h2_hpack_dyn_trim(d);
    while (d->len > 0 && d->size + esz > d->max) h2_hpack_dyn_evict_oldest(d);
    if (d->len >= H2_HPACK_MAX_ENTRIES) h2_hpack_dyn_evict_oldest(d);
    for (int i = d->len; i > 0; i--) d->e[i] = d->e[i - 1];
    d->e[0].name = strdup(name);
    d->e[0].value = strdup(value);
    d->e[0].size = (int)esz;
    if (!d->e[0].name || !d->e[0].value) {
        free(d->e[0].name); free(d->e[0].value);
        d->e[0].name = NULL; d->e[0].value = NULL; d->e[0].size = 0;
        return;
    }
    d->len++;
    d->size += esz;
}

// 索引查表：1..61 静态表；>=62 动态表第 (idx-62) 项（0 = 最新）。返回 0 成功 / -1 越界。
static int h2_hpack_lookup(H2HpackDyn* d, int idx, const char** out_name, const char** out_value) {
    if (idx >= 1 && idx <= 61) {
        if (out_name) *out_name = HPACK_STATIC[idx - 1][0];
        if (out_value) *out_value = HPACK_STATIC[idx - 1][1];
        return 0;
    }
    if (idx >= 62 && d) {
        int di = idx - 62;
        if (di < d->len) {
            if (out_name) *out_name = d->e[di].name;
            if (out_value) *out_value = d->e[di].value;
            return 0;
        }
    }
    return -1;
}

// 解码一个 header block → (name, value) 数组；返回 header 数（nmax 上限）
// M521（缺陷 1234）：dyn 为连接级动态表（NULL = 无状态，只认静态表）。
typedef struct {
    char name[128];
    char value[512];
} H2Header;
static int h2_hpack_decode(H2HpackDyn* dyn, const unsigned char* data, int dlen, H2Header* hdrs, int nmax) {
    int nh = 0;
    int pos = 0;
    while (pos < dlen) {
        unsigned char b = data[pos];
        if (b & 0x80) {
            // 索引引用（静态表 1..61 或动态表 >=62）
            int idx = 0;
            if (h2_hpack_int(data, dlen, &pos, 7, &idx) < 0) return -1;
            const char* nm = NULL;
            const char* vl = NULL;
            if (h2_hpack_lookup(dyn, idx, &nm, &vl) != 0) return -1;
            if (nh >= nmax) return -1;
            snprintf(hdrs[nh].name, sizeof(hdrs[nh].name), "%s", nm);
            snprintf(hdrs[nh].value, sizeof(hdrs[nh].value), "%s", vl);
            nh++;
        } else if (b & 0x40) {
            // 字面量增量索引：name 索引或字面量 + value 字面量 ⇒ 解码后入动态表（RFC 7541 §6.2.1）
            int nidx = 0;
            if (h2_hpack_int(data, dlen, &pos, 6, &nidx) < 0) return -1;
            if (nh >= nmax) return -1;
            char* name = NULL;
            if (nidx == 0) {
                char* nstr = NULL;
                if (h2_hpack_str(data, dlen, &pos, &nstr) < 0) return -1;
                snprintf(hdrs[nh].name, sizeof(hdrs[nh].name), "%s", nstr);
                name = nstr;   // h2_hpack_str 返回 malloc 串，所有权转给 name
            } else {
                const char* nm = NULL;
                if (h2_hpack_lookup(dyn, nidx, &nm, NULL) != 0) return -1;
                snprintf(hdrs[nh].name, sizeof(hdrs[nh].name), "%s", nm);
                name = strdup(nm);
                if (!name) return -1;
            }
            char* val = NULL;
            if (h2_hpack_str(data, dlen, &pos, &val) < 0) { free(name); return -1; }
            snprintf(hdrs[nh].value, sizeof(hdrs[nh].value), "%s", val);
            h2_hpack_dyn_insert(dyn, name, val);
            free(name);
            free(val);
            nh++;
        } else if (b & 0x20) {
            // 动态表大小更新（RFC 7541 §6.3）：改上限 + 逐旧驱逐；超我们声明的上限 ⇒ 解码错
            int sz = 0;
            if (h2_hpack_int(data, dlen, &pos, 5, &sz) < 0) return -1;
            if (dyn) {
                if ((long)sz > dyn->limit) return -1;
                dyn->max = (long)sz;
                h2_hpack_dyn_trim(dyn);
            }
        } else {
            // 字面量无索引 / 从不索引
            int nidx = 0;
            if (h2_hpack_int(data, dlen, &pos, 4, &nidx) < 0) return -1;
            if (nh >= nmax) return -1;
            if (nidx == 0) {
                char* name = NULL;
                if (h2_hpack_str(data, dlen, &pos, &name) < 0) return -1;
                snprintf(hdrs[nh].name, sizeof(hdrs[nh].name), "%s", name);
                free(name);
            } else {
                const char* nm = NULL;
                if (h2_hpack_lookup(dyn, nidx, &nm, NULL) != 0) return -1;
                snprintf(hdrs[nh].name, sizeof(hdrs[nh].name), "%s", nm);
            }
            char* val = NULL;
            if (h2_hpack_str(data, dlen, &pos, &val) < 0) return -1;
            snprintf(hdrs[nh].value, sizeof(hdrs[nh].value), "%s", val);
            free(val);
            nh++;
        }
    }
    return nh;
}

// ==================== 帧层 ====================

static long long h2_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000LL + (long long)(ts.tv_nsec / 1000000);
}

// M529（D1253）：pump 等窗口时的读截止（0 = 不设）。设定后 h2_read_exact 到点即返回 -1，
//   让 h2_pump_window 的 H2_PUMP_TIMEOUT_MS 真的生效（不被 SO_RCVTIMEO=15s / 30s 空闲判据拖住）。
static long long g_h2_read_deadline = 0;

static int h2_read_exact(PxConn* c, const unsigned char** pending, int* plen, unsigned char* buf, int n) {
    int got = 0;
    long long last_ms = h2_now_ms();
    while (got < n && *plen > 0) {
        int take = (n - got) < *plen ? (n - got) : *plen;
        memcpy(buf + got, *pending, (size_t)take);
        *pending += take;
        *plen -= take;
        got += take;
        last_ms = h2_now_ms();
    }
    while (got < n) {
        if (g_h2_read_deadline && h2_now_ms() >= g_h2_read_deadline) return -1;
        ssize_t r = px_conn_read(c, buf + got, (size_t)(n - got));
        if (r > 0) { got += (int)r; last_ms = h2_now_ms(); continue; }
        if (r == 0) return -1; // EOF
        if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
            // M516：空闲超时收口（SO_RCVTIMEO 15s）—— 30s 无进展即断，不无限忙等
            if (h2_now_ms() - last_ms > 30000) return -1;
            px_io_sleep_ms(5);   // M256（缺陷 456）
            continue;
        }
        return -1;
    }
    return 0;
}

// 读一帧（帧头 9 字节 + payload）
static int h2_read_frame(PxConn* c, const unsigned char** pending, int* plen,
                         unsigned char* hdr, unsigned char** payload, int* plen_out,
                         unsigned char* fty, unsigned char* fflags, unsigned int* fstream) {
    if (h2_read_exact(c, pending, plen, hdr, 9) != 0) return -1;
    int len = ((int)hdr[0] << 16) | ((int)hdr[1] << 8) | hdr[2];
    *fty = hdr[3];
    *fflags = hdr[4];
    *fstream = ((unsigned int)hdr[5] << 24) | ((unsigned int)hdr[6] << 16) | ((unsigned int)hdr[7] << 8) | hdr[8];
    if (len > (1 << 20)) return -1;
    *payload = NULL;
    *plen_out = 0;
    if (len > 0) {
        *payload = malloc((size_t)len);
        if (!*payload) return -1;
        if (h2_read_exact(c, pending, plen, *payload, len) != 0) { free(*payload); *payload = NULL; return -1; }
        *plen_out = len;
    }
    return 0;
}

static int h2_read_frame_c(PxConn* c, unsigned char* hdr, unsigned char** payload, int* plen_out,
                           unsigned char* fty, unsigned char* fflags, unsigned int* fstream) {
    const unsigned char* pend = NULL;
    int plen = 0;
    return h2_read_frame(c, &pend, &plen, hdr, payload, plen_out, fty, fflags, fstream);
}

static int h2_read_n(PxConn* c, unsigned char* buf, int n) {
    const unsigned char* pend = NULL;
    int plen = 0;
    return h2_read_exact(c, &pend, &plen, buf, n);
}

// 写一帧
static int h2_write_frame(PxConn* c, unsigned char ty, unsigned char flags, unsigned int stream,
                          const unsigned char* payload, int plen) {
    unsigned char h[9];
    h[0] = (unsigned char)((plen >> 16) & 0xff);
    h[1] = (unsigned char)((plen >> 8) & 0xff);
    h[2] = (unsigned char)(plen & 0xff);
    h[3] = ty;
    h[4] = flags;
    h[5] = (unsigned char)((stream >> 24) & 0xff);
    h[6] = (unsigned char)((stream >> 16) & 0xff);
    h[7] = (unsigned char)((stream >> 8) & 0xff);
    h[8] = (unsigned char)(stream & 0xff);
    if (px_conn_write(c, h, 9) != 9) return -1;
    if (plen > 0 && px_conn_write(c, payload, (size_t)plen) != plen) return -1;
    return 0;
}

// ==================== M516：真帧循环 → 公共管道 ====================
// 口径 v2（docs/HTTP2_DECISION.md · M516）：h2c Upgrade 与 prior-knowledge 都走真帧层；
// 请求经 px_http_dispatch_h2 进公共管道（与 h1.1 / H3 同一张 handler 表），响应经
// PxHttpOut 抽象编码为 HEADERS + DATA 帧（与 H3 同形）。
// · 流控：发送侧遵守 peer 的 SETTINGS_INITIAL_WINDOW_SIZE / WINDOW_UPDATE / MAX_FRAME_SIZE，
//   窗口为 0 时 DATA 排队，收到 WINDOW_UPDATE 后补发 —— 不超窗发 DATA。
// · HPACK：一期只用静态表 + 字面量（RFC 7541 合规；不做动态表引用）。
// · 多流：同一连接上每流独立 req 累积 / 独立响应发送（不串流）。

#define H2_MAX_STREAMS 16
#define H2_DEFAULT_WINDOW 65535L
#define H2_DEFAULT_MAX_FRAME 16384
// M529（D1253）：响应体不再整包缓冲到 16MiB 上限 —— 流式发送：
//   未发字节 ≥ H2_OUT_FLUSH_AT 就 flush（头先发，再按流控窗口分帧发 DATA）；发送窗口为 0 时
//   在连接上 pump 帧等 WINDOW_UPDATE（其余帧排队回放）。内存上界 ≈ H2_OUT_FLUSH_AT + 一帧，与响应体大小无关。
#define H2_OUT_FLUSH_AT (256 * 1024)
#define H2_PUMP_TIMEOUT_MS 15000
#define H2_RQ_BODY_MAX  (16 * 1024 * 1024)

typedef struct H2Conn H2Conn;

typedef struct {
    int used;
    unsigned int id;
    // ── 请求累积 ──
    int got_headers;
    H2Header hdrs[32];
    int nh;
    char method[16];
    char path[4096];
    char authority[256];
    char scheme[16];
    unsigned char* rq_body;
    int rq_blen, rq_bcap;
    int req_done;
    // ── 响应缓冲（out 回调写入 ↓ flush 发送） ──
    int o_begun, o_done, o_status, o_head_only;
    long long o_decl_len;
    char o_ct[256];
    char o_extra[4096];
    unsigned char* o_body;
    int o_blen, o_bcap;
    unsigned char* o_hblock;
    int o_hblen;
    int o_sent_hdr, o_off, o_end_sent;
    long send_window;
    // M529（D1253）：流式发送状态
    struct H2Conn* hc;      // 回指（write 里 flush/pump 需要连接级窗口）
    long long o_sent;       // 已发出的 DATA 载荷字节数（与 o_decl_len 对账）
    int o_aborted;          // 写失败 / 长度不符 ⇒ 不发 END_STREAM（改 RST_STREAM）
} H2Stream;

// M529（D1253）：流式写期间 pump 到的「不能当场处理」的帧（HEADERS/DATA/…）排队，回主循环按序回放
typedef struct H2Pend {
    unsigned char fty, fflags;
    unsigned int fstream;
    int plen;
    unsigned char* payload;
    struct H2Pend* next;
} H2Pend;

struct H2Conn {
    PxConn* c;
    long conn_window;
    long peer_init_window;
    int peer_max_frame;
    char peer[96];
    H2Stream* streams;
    H2HpackDyn hpack;   // M521（缺陷 1234）：连接级 HPACK 动态表（跨请求共享）
    H2Pend* pend_head;  // M529：pump 期间排队的帧（先于 socket 回放）
    H2Pend* pend_tail;
    int pump_active;    // M529：pump 重入闸（写内 pump 只许一层）
};

static void h2_peer_addr(PxConn* c, char* out, int cap) {
    out[0] = 0;
    struct sockaddr_storage ss;
    memset(&ss, 0, sizeof(ss));
    socklen_t sl = sizeof(ss);
    if (getpeername(c->fd, (struct sockaddr*)&ss, &sl) != 0) return;
    if (ss.ss_family == AF_INET) {
        struct sockaddr_in* a = (struct sockaddr_in*)&ss;
        snprintf(out, (size_t)cap, "%s:%d", inet_ntoa(a->sin_addr), ntohs(a->sin_port));
    } else if (ss.ss_family == AF_INET6) {
        struct sockaddr_in6* a6 = (struct sockaddr_in6*)&ss;
        char ip[64];
        if (inet_ntop(AF_INET6, &a6->sin6_addr, ip, sizeof(ip)))
            snprintf(out, (size_t)cap, "[%s]:%d", ip, ntohs(a6->sin6_port));
    }
}

static H2Stream* h2_stream_find(H2Conn* hc, unsigned int id) {
    for (int i = 0; i < H2_MAX_STREAMS; i++)
        if (hc->streams[i].used && hc->streams[i].id == id) return &hc->streams[i];
    return NULL;
}

static void h2_stream_free(H2Stream* s) {
    free(s->rq_body);
    free(s->o_body);
    free(s->o_hblock);
    memset(s, 0, sizeof(*s));
}

static H2Stream* h2_stream_new(H2Conn* hc, unsigned int id) {
    for (int i = 0; i < H2_MAX_STREAMS; i++) {
        H2Stream* s = &hc->streams[i];
        if (!s->used) {
            memset(s, 0, sizeof(*s));
            s->used = 1;
            s->id = id;
            s->hc = hc;   // M529：流式发送需要回指连接
            s->send_window = hc->peer_init_window;
            return s;
        }
    }
    return NULL;
}

static void h2_reap(H2Conn* hc) {
    for (int i = 0; i < H2_MAX_STREAMS; i++)
        if (hc->streams[i].used && hc->streams[i].o_end_sent) h2_stream_free(&hc->streams[i]);
}

// M529（D1253）：该流响亮失败（RST_STREAM，不再发 END_STREAM）。之后该流的 write 一律返回 -1。
static void h2_stream_rst(H2Conn* hc, H2Stream* st, unsigned int code) {
    if (!hc || !st || !st->used || st->o_end_sent) return;
    unsigned char p[4];
    p[0] = (unsigned char)((code >> 24) & 0xff);
    p[1] = (unsigned char)((code >> 16) & 0xff);
    p[2] = (unsigned char)((code >> 8) & 0xff);
    p[3] = (unsigned char)(code & 0xff);
    h2_write_frame(hc->c, 3, 0, st->id, p, 4);
    st->o_aborted = 1;
    st->o_end_sent = 1;
}

// M529（D1253）：pump 期间的帧队列（FIFO；主循环先回放队列再读 socket）
static int h2_pend_push(H2Conn* hc, unsigned char fty, unsigned char fflags, unsigned int fstream,
                        unsigned char* payload, int plen) {
    H2Pend* p = (H2Pend*)calloc(1, sizeof(H2Pend));
    if (!p) return -1;
    p->fty = fty; p->fflags = fflags; p->fstream = fstream; p->payload = payload; p->plen = plen;
    if (hc->pend_tail) hc->pend_tail->next = p; else hc->pend_head = p;
    hc->pend_tail = p;
    return 0;
}

static int h2_pend_pop(H2Conn* hc, unsigned char* fty, unsigned char* fflags, unsigned int* fstream,
                       unsigned char** payload, int* plen) {
    H2Pend* p = hc->pend_head;
    if (!p) return -1;
    hc->pend_head = p->next;
    if (!hc->pend_head) hc->pend_tail = NULL;
    *fty = p->fty; *fflags = p->fflags; *fstream = p->fstream;
    *payload = p->payload; *plen = p->plen;
    free(p);
    return 0;
}

// 取下一帧：先队列（pump 期间排队的）后 socket
static int h2_next_frame(H2Conn* hc, unsigned char* fty, unsigned char* fflags, unsigned int* fstream,
                         unsigned char** payload, int* plen) {
    if (h2_pend_pop(hc, fty, fflags, fstream, payload, plen) == 0) return 0;
    unsigned char hdr[9];
    return h2_read_frame_c(hc->c, hdr, payload, plen, fty, fflags, fstream);
}

// ---- PxHttpOut 的 h2 实现（impl = H2Stream*）：缓冲，dispatch 返回后 flush ----

static void h2_out_begin(PxHttpOut* o, int status, const char* ct, long long body_len,
                         int head_only, int keep_alive, const char* extra_headers) {
    (void)keep_alive;   // h2 无 Connection 语义
    H2Stream* st = (H2Stream*)o->impl;
    st->o_begun = 1;
    st->o_status = status;
    st->o_decl_len = body_len;
    st->o_head_only = head_only;
    snprintf(st->o_ct, sizeof(st->o_ct), "%s", ct ? ct : "");
    snprintf(st->o_extra, sizeof(st->o_extra), "%s", extra_headers ? extra_headers : "");
    st->o_blen = 0;
    st->o_off = 0;
    st->o_sent_hdr = 0;
    st->o_end_sent = 0;
    st->o_done = 0;
    st->o_sent = 0;
    st->o_aborted = 0;
}

static void h2_flush_stream(H2Conn* hc, H2Stream* st);
static int h2_pump_window(H2Conn* hc, H2Stream* st);

// M529（D1253）：流式发送。响应体不再受 16MiB 整包上限约束：
//   · 未发字节 ≥ H2_OUT_FLUSH_AT 就立刻 flush（头先发，再按流控窗口分帧发 DATA）；
//   · 发送窗口为 0（对端还没给 WINDOW_UPDATE）⇒ 在连接上 pump 帧等窗口（其余请求帧排队回放）；
//   · pump 超时 / 对端 RST / 写失败 ⇒ 该流 RST_STREAM（绝不「发一半就 END_STREAM」）。
static int h2_out_write(PxHttpOut* o, const void* buf, size_t n) {
    H2Stream* st = (H2Stream*)o->impl;
    if (n == 0) return 0;
    if (st->o_aborted || st->o_end_sent) return -1;
    if ((size_t)st->o_blen + n > (size_t)st->o_bcap) {
        if (st->o_off > 0) {   // 先压实已发前缀
            int rest = st->o_blen - st->o_off;
            if (rest > 0) memmove(st->o_body, st->o_body + st->o_off, (size_t)rest);
            st->o_blen = rest;
            st->o_off = 0;
        }
        if ((size_t)st->o_blen + n > (size_t)st->o_bcap) {
            size_t nc = st->o_bcap > 0 ? (size_t)st->o_bcap * 2 : 65536;
            while (nc < (size_t)st->o_blen + n) nc *= 2;
            unsigned char* nb = (unsigned char*)realloc(st->o_body, nc);
            if (!nb) { h2_stream_rst(st->hc, st, 0x2); return -1; }
            st->o_body = nb;
            st->o_bcap = (int)nc;
        }
    }
    memcpy(st->o_body + st->o_blen, buf, n);
    st->o_blen += (int)n;
    if (st->o_blen - st->o_off >= H2_OUT_FLUSH_AT && st->hc) {
        h2_flush_stream(st->hc, st);
        while (st->o_blen > st->o_off && !st->o_aborted && !st->o_end_sent) {
            if (h2_pump_window(st->hc, st) <= 0) break;
            h2_flush_stream(st->hc, st);
        }
        if (st->o_blen > st->o_off) {   // 还有没发出去的 ⇒ 响亮失败（RST_STREAM）
            h2_stream_rst(st->hc, st, 0x2);
            return -1;
        }
    }
    return (int)n;
}

static void h2_out_end(PxHttpOut* o) {
    H2Stream* st = (H2Stream*)o->impl;
    st->o_done = 1;
}

static void h2_out_respond(PxHttpOut* o, int status, const char* ct, const char* body,
                           int body_len, int head_only, int keep_alive, const char* extra_headers) {
    int no_body = (status == 204 || status == 304);
    o->begin(o, status, ct, no_body ? 0 : (long long)body_len, head_only, keep_alive, extra_headers);
    if (!head_only && !no_body && body_len > 0) o->write(o, body, (size_t)body_len);
    o->end(o);
}

// ---- 响应编码（HPACK 静态表 + 字面量无索引）----

static int h2_put_str(unsigned char* out, int o, int cap, const char* s) {
    int len = (int)strlen(s);
    if (o < 0 || o + len + 8 > cap) return -1;
    if (len < 127) {
        out[o++] = (unsigned char)len;
    } else {
        out[o++] = 127;
        int v = len - 127;
        while (v >= 128) { out[o++] = (unsigned char)((v % 128) + 128); v /= 128; }
        out[o++] = (unsigned char)v;
    }
    memcpy(out + o, s, (size_t)len);
    return o + len;
}

static int h2_put_hdr(unsigned char* out, int o, int cap, const char* name, const char* val) {
    if (o < 0 || o + 2 > cap) return -1;
    out[o++] = 0x00;   // literal without indexing, new name
    o = h2_put_str(out, o, cap, name);
    return h2_put_str(out, o, cap, val);
}

static int h2_status_static_idx(int s) {
    switch (s) {
        case 200: return 8;
        case 204: return 9;
        case 206: return 10;
        case 304: return 11;
        case 400: return 12;
        case 404: return 13;
        case 500: return 14;
    }
    return 0;
}

static int h2_skip_extra_hdr(const char* n) {
    return strcasecmp(n, "connection") == 0 || strcasecmp(n, "keep-alive") == 0 ||
           strcasecmp(n, "transfer-encoding") == 0 || strcasecmp(n, "upgrade") == 0 ||
           strcasecmp(n, "proxy-connection") == 0 || strcasecmp(n, "http2-settings") == 0 ||
           strcasecmp(n, "content-length") == 0 || strcasecmp(n, "content-type") == 0;
}

// 响应 → HPACK 块（:status + content-type + content-length + 管道 extra）
static void h2_encode_response(H2Stream* st) {
    if (st->o_hblock) { free(st->o_hblock); st->o_hblock = NULL; st->o_hblen = 0; }
    int cap = 4096 + (int)strlen(st->o_extra) * 2 + (int)strlen(st->o_ct) + 512;
    unsigned char* b = (unsigned char*)malloc((size_t)cap);
    if (!b) return;
    int o = 0;
    int idx = h2_status_static_idx(st->o_status);
    if (idx) {
        b[o++] = (unsigned char)(0x80 | idx);
    } else {
        char sv[16];
        snprintf(sv, sizeof(sv), "%d", st->o_status);
        o = h2_put_hdr(b, o, cap, ":status", sv);
    }
    if (o >= 0 && st->o_ct[0]) o = h2_put_hdr(b, o, cap, "content-type", st->o_ct);
    if (o >= 0 && st->o_status != 204 && st->o_status != 304 && st->o_decl_len >= 0) {
        char lv[32];
        snprintf(lv, sizeof(lv), "%lld", st->o_decl_len);
        o = h2_put_hdr(b, o, cap, "content-length", lv);
    }
    const char* p = st->o_extra;
    while (o >= 0 && *p) {
        const char* eol = strstr(p, "\r\n");
        int ln = eol ? (int)(eol - p) : (int)strlen(p);
        char line[1024];
        if (ln > (int)sizeof(line) - 1) ln = (int)sizeof(line) - 1;
        memcpy(line, p, (size_t)ln);
        line[ln] = 0;
        char* colon = strchr(line, ':');
        if (colon && line[0] && line[0] != ' ') {
            *colon = 0;
            char* name = line;
            for (char* q = name; *q; q++) if (*q >= 'A' && *q <= 'Z') *q = (char)(*q - 'A' + 'a');
            char* val = colon + 1;
            while (*val == ' ' || *val == '\t') val++;
            int vl = (int)strlen(val);
            while (vl > 0 && (val[vl - 1] == ' ' || val[vl - 1] == '\t')) val[--vl] = 0;
            if (!h2_skip_extra_hdr(name)) o = h2_put_hdr(b, o, cap, name, val);
        }
        if (!eol) break;
        p = eol + 2;
    }
    if (o < 0) o = 0;
    st->o_hblock = b;
    st->o_hblen = o;
}

// ---- 发送（流控窗口约束；窗口为 0 就停下等 WINDOW_UPDATE）----

// M529（D1253）：流式 flush —— 头在第一次 flush 时发出（body 还没写完也发，content-length 来自 begin）；
//   DATA 按流控窗口/MAX_FRAME_SIZE 分帧，END_STREAM 只打在「全部发完」的最后一帧（或空 DATA）上；
//   声明长度与实际发出不符 ⇒ RST_STREAM（响亮失败），绝不发一半就 END_STREAM。
static void h2_flush_stream(H2Conn* hc, H2Stream* st) {
    if (!st->used || !st->o_begun || st->o_end_sent || st->o_aborted) return;
    if (!st->o_sent_hdr) {
        if (!st->o_hblock) h2_encode_response(st);
        if (!st->o_hblock) return;
        int ended = (st->o_done && st->o_blen == st->o_off);   // 无 body（空响应 / head_only）⇒ 头部直接 END_STREAM
        unsigned char fl = (unsigned char)(0x4 | (ended ? 0x1 : 0x0));
        if (h2_write_frame(hc->c, 1, fl, st->id, st->o_hblock, st->o_hblen) != 0) {
            st->o_aborted = 1;
            st->o_end_sent = 1;
            return;
        }
        st->o_sent_hdr = 1;
        if (ended) { st->o_end_sent = 1; return; }
    }
    while (st->o_off < st->o_blen) {
        long avail = hc->conn_window < st->send_window ? hc->conn_window : st->send_window;
        if (avail <= 0) return;   // 等 WINDOW_UPDATE（h2_out_write 里 pump 等；不超窗发）
        int chunk = st->o_blen - st->o_off;
        if (chunk > hc->peer_max_frame) chunk = hc->peer_max_frame;
        if ((long)chunk > avail) chunk = (int)avail;
        int last = (st->o_done && (st->o_off + chunk >= st->o_blen));
        if (h2_write_frame(hc->c, 0, last ? 0x1 : 0x0, st->id, st->o_body + st->o_off, chunk) != 0) {
            st->o_aborted = 1;
            st->o_end_sent = 1;
            return;
        }
        st->o_off += chunk;
        st->o_sent += chunk;
        hc->conn_window -= chunk;
        st->send_window -= chunk;
        if (last) { st->o_end_sent = 1; return; }
    }
    if (!st->o_done) return;
    // 到这里：body 已全部发出（o_off == o_blen）但 END_STREAM 还没发
    if (!st->o_head_only && st->o_decl_len >= 0 && st->o_sent != st->o_decl_len) {
        h2_stream_rst(hc, st, 0x2);   // 声明长度 ≠ 实发 ⇒ 响亮失败
        return;
    }
    if (h2_write_frame(hc->c, 0, 0x1, st->id, NULL, 0) != 0) {
        st->o_aborted = 1;
        st->o_end_sent = 1;
        return;
    }
    st->o_end_sent = 1;
}

static void h2_flush_all(H2Conn* hc) {
    for (int i = 0; i < H2_MAX_STREAMS; i++)
        if (hc->streams[i].used) h2_flush_stream(hc, &hc->streams[i]);
}

// ---- 请求派发：H2Stream → req dict → 公共管道 ----

static void h2_dispatch(H2Conn* hc, H2Stream* st) {
    if (st->req_done) return;
    st->req_done = 1;
    LXValue req = px_dict();
    px_root_push_keep(req);
    LXValue hdr = px_dict();
    PX_KEEP(hdr);
    int has_host = 0;
    for (int i = 0; i < st->nh; i++) {
        const char* n = st->hdrs[i].name;
        if (n[0] == ':') continue;
        if (strcasecmp(n, "host") == 0) has_host = 1;
        px_dict_set(hdr, n, px_str(st->hdrs[i].value));
    }
    if (!has_host && st->authority[0]) px_dict_set(hdr, "Host", px_str(st->authority));
    px_dict_set(req, "method", px_str(st->method[0] ? st->method : "GET"));
    px_dict_set(req, "path", px_str(st->path[0] ? st->path : "/"));
    px_dict_set(req, "authority", px_str(st->authority));
    px_dict_set(req, "scheme", px_str(st->scheme));
    px_dict_set(req, "headers", hdr);
    px_dict_set(req, "body", px_str_len(st->rq_body ? (const char*)st->rq_body : "", st->rq_blen));
    px_dict_set(req, "remote", px_str(hc->peer));
    PxHttpOut out;
    memset(&out, 0, sizeof(out));
    out.impl = st;
    out.respond = h2_out_respond;
    out.begin = h2_out_begin;
    out.write = h2_out_write;
    out.end = h2_out_end;
    px_http_dispatch_h2(&out, req, 1);
    px_root_pop();
    h2_flush_stream(hc, st);
}

// ---- 连接级状态 ----

static void h2_apply_settings(H2Conn* hc, const unsigned char* payload, int plen) {
    for (int i = 0; i + 6 <= plen; i += 6) {
        unsigned int id2 = ((unsigned int)payload[i] << 8) | payload[i + 1];
        unsigned int v = ((unsigned int)payload[i + 2] << 24) | ((unsigned int)payload[i + 3] << 16) |
                         ((unsigned int)payload[i + 4] << 8) | (unsigned int)payload[i + 5];
        if (id2 == 4) {          // SETTINGS_INITIAL_WINDOW_SIZE
            long nv = (long)v;
            long delta = nv - hc->peer_init_window;
            hc->peer_init_window = nv;
            for (int k = 0; k < H2_MAX_STREAMS; k++)
                if (hc->streams[k].used) hc->streams[k].send_window += delta;
        } else if (id2 == 5) {   // SETTINGS_MAX_FRAME_SIZE
            if (v >= 16384 && v <= 16777215) hc->peer_max_frame = (int)v;
        }
    }
}

// M529（D1253）：流式发送窗口为 0 时，在连接上 pump 帧等 WINDOW_UPDATE。
//   返回 1 = 拿到了窗口更新（调用方重试 flush）；0 = 超时/重入；-1 = 对端 RST 该流 / GOAWAY / 读错。
//   只当场处理连接控制帧（WINDOW_UPDATE / SETTINGS / PING / RST_STREAM / GOAWAY）；
//   其余（新请求的 HEADERS、DATA…）按到达顺序排队，主循环 h2_next_frame 先队列后 socket 回放。
static int h2_pump_window(H2Conn* hc, H2Stream* st) {
    if (hc->pump_active) return 0;
    hc->pump_active = 1;
    int rc = 0;
    long long to_ms = H2_PUMP_TIMEOUT_MS;
    const char* te = getenv("PX_H2_PUMP_TIMEOUT_MS");   // 测试钩子（负控/饥饿用例缩短等待）
    if (te && te[0]) { long v = atol(te); if (v > 0 && v < 600000) to_ms = v; }
    long long deadline = h2_now_ms() + to_ms;
    // 读截止 + 短 SO_RCVTIMEO：让 pump 超时按 to_ms 收口（默认 SO_RCVTIMEO=15s 会把等待拖长）
    struct timeval oldtv;
    socklen_t oldtl = sizeof(oldtv);
    int have_old = (getsockopt(hc->c->fd, SOL_SOCKET, SO_RCVTIMEO, &oldtv, &oldtl) == 0);
    struct timeval ntv;
    ntv.tv_sec = 0;
    ntv.tv_usec = 100 * 1000;
    setsockopt(hc->c->fd, SOL_SOCKET, SO_RCVTIMEO, &ntv, sizeof(ntv));
    long long old_deadline = g_h2_read_deadline;
    g_h2_read_deadline = deadline;
    while (h2_now_ms() < deadline) {
        unsigned char hdr[9];
        unsigned char* payload = NULL;
        int plen = 0;
        unsigned char fty = 0, fflags = 0;
        unsigned int fstream = 0;
        if (h2_read_frame_c(hc->c, hdr, &payload, &plen, &fty, &fflags, &fstream) != 0) { rc = -1; break; }
        if (fty == 8) {   // WINDOW_UPDATE
            if (plen >= 4) {
                unsigned int inc = ((unsigned int)payload[0] << 24) | ((unsigned int)payload[1] << 16) |
                                   ((unsigned int)payload[2] << 8) | (unsigned int)payload[3];
                inc &= 0x7fffffffu;
                if (fstream == 0) hc->conn_window += inc;
                else {
                    H2Stream* s2 = h2_stream_find(hc, fstream);
                    if (s2) s2->send_window += inc;
                }
                rc = 1;
            }
            free(payload);
            break;   // 回到调用方重试 flush（窗口可能仍为 0 ⇒ 再来一轮 pump）
        }
        if (fty == 4) {   // SETTINGS
            if (!(fflags & 0x1)) {
                h2_apply_settings(hc, payload, plen);
                h2_write_frame(hc->c, 4, 0x1, 0, NULL, 0);
                rc = 1;   // INITIAL_WINDOW_SIZE 可能调大 ⇒ 让调用方重试
            }
            free(payload);
            if (rc == 1) break;
            continue;
        }
        if (fty == 6) {   // PING
            if (!(fflags & 0x1) && plen == 8) h2_write_frame(hc->c, 6, 0x1, 0, payload, 8);
            free(payload);
            continue;
        }
        if (fty == 7) { free(payload); rc = -1; break; }   // GOAWAY
        if (fty == 3) {   // RST_STREAM
            if (fstream == st->id) { free(payload); rc = -1; break; }
            H2Stream* s2 = h2_stream_find(hc, fstream);
            if (s2) h2_stream_free(s2);
            free(payload);
            continue;
        }
        if (h2_pend_push(hc, fty, fflags, fstream, payload, plen) != 0) { free(payload); rc = -1; break; }
        // payload 所有权已交给队列
    }
    g_h2_read_deadline = old_deadline;
    if (have_old) setsockopt(hc->c->fd, SOL_SOCKET, SO_RCVTIMEO, &oldtv, sizeof(oldtv));
    hc->pump_active = 0;
    return rc;
}

static H2Conn* h2_conn_new(PxConn* c) {
    H2Conn* hc = (H2Conn*)calloc(1, sizeof(H2Conn));
    if (!hc) return NULL;
    hc->c = c;
    hc->conn_window = H2_DEFAULT_WINDOW;
    hc->peer_init_window = H2_DEFAULT_WINDOW;
    hc->peer_max_frame = H2_DEFAULT_MAX_FRAME;
    hc->streams = (H2Stream*)calloc(H2_MAX_STREAMS, sizeof(H2Stream));
    if (!hc->streams) { free(hc); return NULL; }
    h2_peer_addr(c, hc->peer, (int)sizeof(hc->peer));
    // M521（缺陷 1234）：动态表初始化 + 服务端 SETTINGS 显式声明 HEADER_TABLE_SIZE=4096
    //   （修前只发 ENABLE_PUSH=0，默认 4096 但未声明；显式声明后对端 0x20 超过 4096 即解码错）
    hc->hpack.max = H2_HPACK_TABLE_LIMIT;
    hc->hpack.limit = H2_HPACK_TABLE_LIMIT;
    // 服务端 SETTINGS：HEADER_TABLE_SIZE=4096 + ENABLE_PUSH=0（RFC 9113 §6.5.2；不做 server push）
    unsigned char s[12] = {
        0x00, 0x01, 0x00, 0x00, 0x10, 0x00,
        0x00, 0x02, 0x00, 0x00, 0x00, 0x00
    };
    h2_write_frame(c, 4, 0, 0, s, 12);
    return hc;
}

static void h2_conn_free(H2Conn* hc) {
    if (!hc) return;
    for (int i = 0; i < H2_MAX_STREAMS; i++)
        if (hc->streams[i].used) h2_stream_free(&hc->streams[i]);
    while (hc->pend_head) {   // M529：清 pump 期间排队的帧
        H2Pend* p = hc->pend_head;
        hc->pend_head = p->next;
        free(p->payload);
        free(p);
    }
    h2_hpack_dyn_clear(&hc->hpack);
    free(hc->streams);
    free(hc);
}

static void h2_frame_loop(H2Conn* hc) {
    for (;;) {
        unsigned char hdr[9];
        unsigned char* payload = NULL;
        int plen_out = 0;
        unsigned char fty = 0, fflags = 0;
        unsigned int fstream = 0;
        if (h2_next_frame(hc, &fty, &fflags, &fstream, &payload, &plen_out) != 0) break;
        int quit = 0;
        switch (fty) {
            case 0: {   // DATA
                H2Stream* st = h2_stream_find(hc, fstream);
                int off = 0, dlen = plen_out;
                if (fflags & 0x8) {   // PADDED
                    if (dlen < 1) { dlen = 0; }
                    else { int pad = payload[0]; off = 1; dlen -= 1 + pad; if (dlen < 0) dlen = 0; }
                }
                if (st && !st->req_done) {
                    if (st->rq_blen + dlen <= H2_RQ_BODY_MAX) {
                        if (st->rq_blen + dlen > st->rq_bcap) {
                            int nc = st->rq_bcap > 0 ? st->rq_bcap * 2 : 4096;
                            while (nc < st->rq_blen + dlen) nc *= 2;
                            unsigned char* nb = (unsigned char*)realloc(st->rq_body, (size_t)nc);
                            if (nb) { st->rq_body = nb; st->rq_bcap = nc; }
                        }
                        if (st->rq_blen + dlen <= st->rq_bcap) {
                            if (dlen > 0) memcpy(st->rq_body + st->rq_blen, payload + off, (size_t)dlen);
                            st->rq_blen += dlen;
                        }
                    }
                    if (fflags & 0x1) h2_dispatch(hc, st);   // END_STREAM
                }
                if (plen_out > 0) {
                    unsigned char wu[4];
                    unsigned int inc = (unsigned int)plen_out;
                    wu[0] = (unsigned char)((inc >> 24) & 0xff);
                    wu[1] = (unsigned char)((inc >> 16) & 0xff);
                    wu[2] = (unsigned char)((inc >> 8) & 0xff);
                    wu[3] = (unsigned char)(inc & 0xff);
                    h2_write_frame(hc->c, 8, 0, 0, wu, 4);
                    // M529：dispatch 里的 pump 可能把该流回收/重置（st->id 清 0）⇒ 用帧上的流号
                    if (st) h2_write_frame(hc->c, 8, 0, fstream, wu, 4);
                }
                break;
            }
            case 1: {   // HEADERS
                unsigned int sid = fstream;
                if (sid == 0 || (sid & 1) == 0) break;
                H2Stream* st = h2_stream_find(hc, sid);
                if (!st) st = h2_stream_new(hc, sid);
                if (!st) break;
                int poff = 0, hl = plen_out;
                if (fflags & 0x8) {
                    if (hl < 1) { hl = 0; }
                    else { int pad = payload[0]; poff = 1; hl -= 1 + pad; if (hl < 0) hl = 0; }
                }
                if (fflags & 0x20) { poff += 5; hl -= 5; if (hl < 0) hl = 0; }
                unsigned char* hbuf = (unsigned char*)malloc((size_t)(hl > 0 ? hl : 1));
                int hblen = hl > 0 ? hl : 0;
                if (!hbuf) break;
                if (hblen > 0) memcpy(hbuf, payload + poff, (size_t)hblen);
                free(payload); payload = NULL;
                int hflags = fflags;
                while (!(hflags & 0x4)) {   // CONTINUATION 直到 END_HEADERS
                    unsigned char* cp = NULL;
                    int cplen = 0;
                    unsigned char cty = 0, cfl = 0;
                    unsigned int cst = 0;
                    // M529：走 h2_next_frame（先队列后 socket）—— pump 期间排队的 CONTINUATION 也按序取到
                    if (h2_next_frame(hc, &cty, &cfl, &cst, &cp, &cplen) != 0) {
                        free(hbuf); hbuf = NULL; quit = 1; break;
                    }
                    if (cty != 9 || cst != sid) { free(cp); free(hbuf); hbuf = NULL; quit = 1; break; }
                    unsigned char* nb = (unsigned char*)realloc(hbuf, (size_t)(hblen + cplen));
                    if (!nb) { free(cp); free(hbuf); hbuf = NULL; quit = 1; break; }
                    hbuf = nb;
                    if (cplen > 0) memcpy(hbuf + hblen, cp, (size_t)cplen);
                    hblen += cplen;
                    hflags = cfl;
                    free(cp);
                }
                if (!hbuf) { if (quit) break; }
                if (hbuf) {
                    int nh = h2_hpack_decode(&hc->hpack, hbuf, hblen, st->hdrs, 32);
                    free(hbuf);
                    if (nh < 0) { quit = 1; break; }
                    st->nh = nh;
                    st->method[0] = 0; st->path[0] = 0; st->authority[0] = 0; st->scheme[0] = 0;
                    for (int i = 0; i < nh; i++) {
                        const char* n = st->hdrs[i].name;
                        const char* v = st->hdrs[i].value;
                        if (strcmp(n, ":method") == 0) snprintf(st->method, sizeof(st->method), "%s", v);
                        else if (strcmp(n, ":path") == 0) snprintf(st->path, sizeof(st->path), "%s", v);
                        else if (strcmp(n, ":authority") == 0) snprintf(st->authority, sizeof(st->authority), "%s", v);
                        else if (strcmp(n, ":scheme") == 0) snprintf(st->scheme, sizeof(st->scheme), "%s", v);
                    }
                    st->got_headers = 1;
                    if (fflags & 0x1) h2_dispatch(hc, st);   // END_STREAM
                }
                break;
            }
            case 3: {   // RST_STREAM
                H2Stream* st = h2_stream_find(hc, fstream);
                if (st) h2_stream_free(st);
                break;
            }
            case 4: {   // SETTINGS
                if (!(fflags & 0x1)) {
                    h2_apply_settings(hc, payload, plen_out);
                    h2_write_frame(hc->c, 4, 0x1, 0, NULL, 0);   // ACK
                    h2_flush_all(hc);
                }
                break;
            }
            case 6: {   // PING
                if (!(fflags & 0x1) && plen_out == 8) h2_write_frame(hc->c, 6, 0x1, 0, payload, 8);
                break;
            }
            case 8: {   // WINDOW_UPDATE
                if (plen_out >= 4) {
                    unsigned int inc = ((unsigned int)payload[0] << 24) | ((unsigned int)payload[1] << 16) |
                                       ((unsigned int)payload[2] << 8) | (unsigned int)payload[3];
                    inc &= 0x7fffffffu;
                    if (fstream == 0) hc->conn_window += inc;
                    else {
                        H2Stream* st = h2_stream_find(hc, fstream);
                        if (st) st->send_window += inc;
                    }
                    h2_flush_all(hc);
                }
                break;
            }
            case 7:     // GOAWAY
                quit = 1;
                break;
            default:    // PRIORITY / PUSH_PROMISE / 未知：忽略
                break;
        }
        if (payload) { free(payload); payload = NULL; }
        h2_reap(hc);
        if (quit) break;
    }
}

// ==================== 入口（runtime.c 调用） ====================

// prior-knowledge：h1.1 请求行解析已消费 preface 的前 18 字节（"PRI * HTTP/2.0\r\n\r\n"），
// 余下 6 字节 "SM\r\n\r\n" 经 px_conn_pushback 留在连接里 —— 这里读完它即进帧循环。
void px_h2_serve_prior(void* cp) {
    PxConn* c = (PxConn*)cp;
    struct timeval tv = { 15, 0 };
    setsockopt(c->fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    unsigned char tail[6];
    if (h2_read_n(c, tail, 6) != 0 || memcmp(tail, "SM\r\n\r\n", 6) != 0) return;
    H2Conn* hc = h2_conn_new(c);
    if (!hc) return;
    h2_frame_loop(hc);
    h2_conn_free(hc);
}

// M517：h2 over TLS —— ALPN 协商到 h2 的连接在连接起点调用：直接读 24 字节前导
//   （不经过 HTTP/1.1 请求行解析）；不匹配（如对端发 HTTP/1.1 文本）⇒ 写
//   GOAWAY(PROTOCOL_ERROR) 后返回（不按 HTTP/1.1 服务；RFC 9113 §3.2）。
void px_h2_serve_alpn(void* cp) {
    PxConn* c = (PxConn*)cp;
    struct timeval tv = { 15, 0 };
    setsockopt(c->fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    static const unsigned char PREFACE[24] = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n";
    unsigned char pre[24];
    if (h2_read_n(c, pre, 24) != 0) return;
    if (memcmp(pre, PREFACE, 24) != 0) {
        unsigned char go[8];
        memset(go, 0, sizeof(go));
        go[7] = 1;   // 错误码 PROTOCOL_ERROR（RFC 9113 §7）
        h2_write_frame(c, 7, 0, 0, go, 8);
        return;
    }
    H2Conn* hc = h2_conn_new(c);
    if (!hc) return;
    h2_frame_loop(hc);
    h2_conn_free(hc);
}

// h2c Upgrade：h1.1 请求已解析（req dict 齐）→ 写 101 → 读 preface/首帧 SETTINGS →
// 原请求作为 stream 1 经公共管道 → 继续帧循环。
void px_h2_serve_upgrade(void* cp, LXValue req) {
    PxConn* c = (PxConn*)cp;
    static const char sw[] = "HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: h2c\r\n\r\n";
    px_conn_write(c, sw, (int)(sizeof(sw) - 1));
    struct timeval tv = { 15, 0 };
    setsockopt(c->fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    static const unsigned char PREFACE[24] = "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n";
    unsigned char pre[24];
    if (h2_read_n(c, pre, 24) != 0 || memcmp(pre, PREFACE, 24) != 0) return;
    H2Conn* hc = h2_conn_new(c);
    if (!hc) return;
    // RFC 7540 §3.2：preface 之后第一帧必是客户端 SETTINGS —— 先吃它（INITIAL_WINDOW_SIZE 等
    // 影响 stream 1 的发送窗口），再派发 stream 1。
    {
        unsigned char hdr[9];
        unsigned char* payload = NULL;
        int plen_out = 0;
        unsigned char fty = 0, fflags = 0;
        unsigned int fstream = 0;
        if (h2_read_frame_c(c, hdr, &payload, &plen_out, &fty, &fflags, &fstream) != 0) {
            h2_conn_free(hc);
            return;
        }
        if (fty == 4 && !(fflags & 0x1)) {
            h2_apply_settings(hc, payload, plen_out);
            h2_write_frame(c, 4, 0x1, 0, NULL, 0);
        }
        if (payload) free(payload);
    }
    H2Stream* st = h2_stream_new(hc, 1);
    if (st) {
        PxHttpOut out;
        memset(&out, 0, sizeof(out));
        out.impl = st;
        out.respond = h2_out_respond;
        out.begin = h2_out_begin;
        out.write = h2_out_write;
        out.end = h2_out_end;
        px_http_dispatch_h2_pre(&out, req, 1);
        h2_flush_all(hc);
        h2_reap(hc);
    }
    h2_frame_loop(hc);
    h2_conn_free(hc);
}
