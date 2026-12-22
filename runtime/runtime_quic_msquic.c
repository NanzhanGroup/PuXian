// 普贤 (PuXian) C 运行时 — QUIC 传输级绑定 · Windows msquic 后端（M530 S2）
// ----------------------------------------------------------------------------
// 契约：与 runtime_quic.c（ngtcp2 后端）导出同一组符号（runtime.h 290–330 行）：
//   · px_quic_raw_* 家族（h3 层 runtime_h3.c 只经它访问底层 —— 22 个 h3_* 原样复用）
//   · px_register_quic()：27 个 quic_* 语言内置（全局 + FFI 同 ngtcp2 后端）
//   · px_quic_raw_h3_* / set_conn_cb / set_conn_recycle_cb 等边角接口
// 机制：msquic 2.6.5（OpenSSL flavor · runtime/third_party/msquic/）是**回调/事件模型**，
//   而上述接口是**阻塞语义** ⇒ 本文件是「回调 → 流缓冲 / 标志 → 条件变量阻塞等待」的桥：
//     · msquic 线程（回调）只碰 C 级状态（g_mu 保护）：把 RECEIVE 拷进流缓冲、置 FIN/关闭标志、
//       broadcast g_cv。**不触碰任何普贤值**（GC 不在 msquic 线程上跑）。
//     · 语言层线程（阻塞接口）在 g_cv 上等。
//     · 托管 listener（h3_listen*）每连接起一个 pthread「连接线程」跑 conn_cb，
//       px_gc_thread_enter/leave（与 ngtcp2 后端 quic_srv_conn_thr 同口径）。
// 语义对齐要点（逐条对齐 ngtcp2 后端）：
//   · sid = QUIC 流号（同 ngtcp2：client bidi 0,4,8…；server uni 3,7,11…）——msquic STREAM_ID 同源。
//   · connect 完成即开首条 bidi 流（sid 0）—— h3_client_send_request 依赖 first_stream。
//   · send_on(len=0, fin=1) = 空 FIN（StreamShutdown GRACEFUL）—— M529 D1253 口径。
//   · 每次 StreamSend 各自 malloc 缓冲、SEND_COMPLETE 释放（S0 坑 2：缓冲须活到 SEND_COMPLETE）。
//   · 先 StreamStart 再 StreamSend（S0 坑 3）。
//   · PeerBidiStreamCount / PeerUnidiStreamCount 必须显式设（S0 坑 1：默认 0 ⇒ 无 PEER_STREAM_STARTED）。
//   · 关流：SHUTDOWN_COMPLETE 置 shut，**缓冲读空**才回收槽（h3 的读缓冲可能在事件之后）。
//   · 关连接：StreamClose 各流 → ConnectionShutdown(CONNECTION_CLOSE) → ConnectionClose
//     （msquic 关闭返回后不再有回调 ⇒ 槽位可安全复用）。
// 未覆盖（msquic 2.6.5 无对应能力；响亮降级，不静默）：
//   · 0-RTT：quic_connect_0rtt 降级 1-RTT resume；quic_0rtt_save 返回 ""、0rtt_rejected 恒 false
//   · quic_migrate → false（无「从指定本地地址拨出」API）
//   · quic_extend_max_streams → false · quic_streams_left → -1
//   （M531 之后按需补；M530 验收只认 H3 端到端 —— 见 M530-PLAN §二）
// 构建：tools/px --target x86_64-windows --with-quic（Windows 默认仍 --no-quic，M531 才翻）。
//   mingw 口径：-DQUIC_API_ENABLE_PREVIEW_FEATURES + sal_compat.h（本文件内联）+ msquic.lib。
// wine 台架：只认 env PX_MSQ_WINE_WORKAROUND=1 的两条 SetParam（ProcessorCount=1 / RECV_DSCP），
//   真机不带 —— 第三个 workaround（前缀 build<17763）由台架的前缀 registry 做（见 M527-S0-WINE.md）。
#include "runtime.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdarg.h>
#include <time.h>
#include <errno.h>
#include <ws2ipdef.h>
#include <mstcpip.h>
#ifdef __MINGW32__
/* mingw-w64 的 mstcpip.h 只声明 Ex 变体；msquic 的 QuicAddrFromString 调这个（S0 坑 5） */
LONG NTAPI RtlIpv6StringToAddressA(PCSTR S, PCSTR *Terminator, IN6_ADDR *Addr);
#endif
#include "sal_compat.h"           /* SAL 注解吞掉（mingw 的 sal.h 不全） */
#define QUIC_API_ENABLE_PREVIEW_FEATURES 1
#include "msquic.h"
#include "msquicp.h"               /* QUIC_PARAM_GLOBAL_DATAPATH_DSCP_RECV_ENABLED */

/* mbedtls：空 cert/key 的默认 listener 生成自签 PEM（msquic 只收文件路径，不收内存证书） */
#include <mbedtls/pk.h>
#include <mbedtls/ecp.h>
#include <mbedtls/x509_crt.h>
#include <mbedtls/ctr_drbg.h>
#include <mbedtls/entropy.h>

/* ===================== 常量 / 全局状态 ===================== */
#define MSQ_LISTENERS  64
#define MSQ_CONNS      PX_QUIC_CONN_MAX
#define MSQ_STREAMS    24
#define MSQ_ACCEPT_Q   64
#define MSQ_RXBUF_MAX  (4u << 20)   /* 单流接收缓冲上限（同 ngtcp2 后端 4MB） */
#define MSQ_ALPN_N     3

static const QUIC_API_TABLE *g_mq = NULL;
static HQUIC g_reg = NULL;
static int   g_init = 0;

/* M531：动态加载 msquic.dll（只导出 MsQuicOpenVersion 一个入口；其余 API 经 g_mq 函数表） */
typedef QUIC_STATUS (*px_msq_open_fn)(uint32_t, const void **);
static HMODULE g_msq_dll = NULL;

static pthread_mutex_t g_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t  g_cv = PTHREAD_COND_INITIALIZER;

static px_quic_conn_cb        g_conn_cb = NULL;      /* h3_listen（无显式 cb 的那支）用 */
static void                  *g_conn_ud = NULL;
static px_quic_conn_recycle_cb g_recycle_cb = NULL;

static int64_t g_epoch = 0, g_alloc_ok = 0, g_alloc_fail = 0, g_live_peak = 0;
static int64_t g_peer_closed_cnt = 0;

struct msq_conn;

typedef struct msq_stream {
    int      used;
    int      dying;              /* 正在释放（槽位不可再分配，防并发踩） */
    int      uni;
    int64_t  sid;
    HQUIC    h;
    uint8_t *buf; size_t len, cap;
    int      fin;                /* 对端 FIN（或 ABORT）已到 */
    int      shut;               /* SHUTDOWN_COMPLETE 已到 */
    int      fin_sent;           /* 本端已给该流发 FIN（关连接前要等它 ack：shut=1） */
    struct msq_conn *owner;
} msq_stream;

typedef struct msq_conn {
    int      used;
    HQUIC    h;
    HQUIC    cfg;
    int64_t  epoch;
    int      owner_listener;     /* >0：listener 托管（accept 队列 / 连接线程） */
    int      hs_done;
    int      peer_closed;
    int      closing;
    int      resumed;
    char     peer[64];
    px_quic_conn_cb cb;          /* 托管连接的 conn_cb（NULL → echo） */
    void    *ud;
    uint8_t *ticket; size_t ticket_len;   /* 会话票据（RESUMPTION_TICKET_RECEIVED） */
    int      ticket_seen;
    int      pending_sends;      /* 已 StreamSend 尚未 SEND_COMPLETE（= 未确认）的发送数 */
    msq_stream st[MSQ_STREAMS];
} msq_conn;

typedef struct msq_listener {
    int     used;
    HQUIC   h;
    HQUIC   cfg;
    int     port;
    int     managed;             /* 1 = 托管（每连接起连接线程） */
    int     max_client_bidi;
    px_quic_conn_cb cb;
    void   *ud;
    int64_t q[MSQ_ACCEPT_Q];     /* 阻塞 accept 队列（非托管） */
    int     qn;
    int     stopped;
} msq_listener;

static msq_listener g_lis[MSQ_LISTENERS];
static msq_conn     g_conn[MSQ_CONNS];

static void msq_log(const char *fmt, ...) {
    va_list ap;
    fprintf(stderr, "[quic-msquic] ");
    va_start(ap, fmt);
    vfprintf(stderr, fmt, ap);
    va_end(ap);
    fputc('\n', stderr);
    fflush(stderr);
}

/* msquic 的异步 API（StreamSend / StreamStart / ConnectionStart）成功时返回
   QUIC_STATUS_SUCCESS(0) 或 QUIC_STATUS_PENDING(0x703e5) —— 两者都算成功 */
static int msq_qok(QUIC_STATUS st) {
    return st == QUIC_STATUS_SUCCESS || st == QUIC_STATUS_PENDING;
}

/* ===================== 时间 / 等待 ===================== */
static int64_t msq_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void msq_deadline_ts(struct timespec *ts, int timeout_ms) {
    struct timespec now;
    clock_gettime(CLOCK_REALTIME, &now);
    long long ns = (long long)now.tv_nsec + (long long)(timeout_ms % 1000) * 1000000LL;
    ts->tv_sec = now.tv_sec + timeout_ms / 1000 + (time_t)(ns / 1000000000LL);
    ts->tv_nsec = (long)(ns % 1000000000LL);
}

/* 需持 g_mu。timeout_ms<=0 立即返回 */
static int msq_wait_locked(int timeout_ms) {
    struct timespec ts;
    if (timeout_ms <= 0) return ETIMEDOUT;
    msq_deadline_ts(&ts, timeout_ms);
    return pthread_cond_timedwait(&g_cv, &g_mu, &ts);
}

/* 需持 g_mu */
static msq_listener *msq_lis_get_locked(int64_t id) {
    if (id < 1 || id > MSQ_LISTENERS) return NULL;
    msq_listener *ql = &g_lis[id - 1];
    return ql->used ? ql : NULL;
}
static msq_conn *msq_conn_get_locked(int64_t id) {
    if (id < 1 || id > MSQ_CONNS) return NULL;
    msq_conn *c = &g_conn[id - 1];
    return c->used ? c : NULL;
}
static msq_stream *msq_stream_get_locked(msq_conn *c, int64_t sid) {
    if (!c) return NULL;
    for (int i = 0; i < MSQ_STREAMS; i++)
        if (c->st[i].used && !c->st[i].dying && c->st[i].sid == sid) return &c->st[i];
    return NULL;
}
/* 需持 g_mu */
static msq_stream *msq_stream_new_locked(msq_conn *c, int64_t sid, int uni) {
    msq_stream *s = msq_stream_get_locked(c, sid);
    if (s) return s;
    for (int i = 0; i < MSQ_STREAMS; i++) {
        if (!c->st[i].used) {
            memset(&c->st[i], 0, sizeof(c->st[i]));
            c->st[i].used = 1;
            c->st[i].sid = sid;
            c->st[i].uni = uni;
            c->st[i].owner = c;
            return &c->st[i];
        }
    }
    return NULL;    /* 槽满 */
}

/* 需持 g_mu：分配连接槽（caller 填 h / cfg）。返回 cid 或 -1 */
static int64_t msq_alloc_conn_locked(int lid, px_quic_conn_cb cb, void *ud) {
    for (int i = 0; i < MSQ_CONNS; i++) {
        if (!g_conn[i].used) {
            msq_conn *c = &g_conn[i];
            memset(c, 0, sizeof(*c));
            c->used = 1;
            c->epoch = ++g_epoch;
            c->owner_listener = lid;
            c->cb = cb; c->ud = ud;
            g_alloc_ok++;
            int64_t live = 0;
            for (int k = 0; k < MSQ_CONNS; k++) if (g_conn[k].used) live++;
            if (live > g_live_peak) g_live_peak = live;
            return i + 1;
        }
    }
    g_alloc_fail++;
    if (g_alloc_fail == 1 || (g_alloc_fail % 1000) == 0)
        msq_log("连接槽满（上限 %d）—— 累计失败 %lld 次（响亮记账，不再静默）",
                MSQ_CONNS, (long long)g_alloc_fail);
    return -1;
}

/* ===================== 地址格式化 ===================== */
static void msq_addr_str(const QUIC_ADDR *a, char *out, size_t n) {
    if (!out || n == 0) return;
    out[0] = 0;
    if (!a) return;
    char ip[64];
    if (a->Ipv4.sin_family == AF_INET) {
        if (!inet_ntop(AF_INET, (void *)&a->Ipv4.sin_addr, ip, sizeof(ip))) return;
        snprintf(out, n, "%s:%u", ip, (unsigned)ntohs(a->Ipv4.sin_port));
    } else if (a->Ipv6.sin6_family == AF_INET6) {
        if (!inet_ntop(AF_INET6, (void *)&a->Ipv6.sin6_addr, ip, sizeof(ip))) return;
        snprintf(out, n, "[%s]:%u", ip, (unsigned)ntohs(a->Ipv6.sin6_port));
    }
}

/* ===================== 初始化 ===================== */
static void msq_wine_workaround(void) {
    /* 仅 wine 台架（tests）：env 开关；真机不带 —— 见 M527-S0-WINE.md §「S2 后端要用的口径」 */
    const char *e = getenv("PX_MSQ_WINE_WORKAROUND");
    if (!e || !*e || e[0] == '0') return;
    QUIC_GLOBAL_EXECUTION_CONFIG *ec =
        (QUIC_GLOBAL_EXECUTION_CONFIG *)calloc(1, sizeof(QUIC_GLOBAL_EXECUTION_CONFIG) + 8);
    if (ec) {
        ec->Flags = QUIC_GLOBAL_EXECUTION_CONFIG_FLAG_NONE;
        ec->ProcessorCount = 1;
        ec->ProcessorList[0] = 0;
        QUIC_STATUS st = g_mq->SetParam(NULL, QUIC_PARAM_GLOBAL_EXECUTION_CONFIG,
                                        sizeof(QUIC_GLOBAL_EXECUTION_CONFIG), ec);
        free(ec);
        if (st) msq_log("wine workaround: EXECUTION_CONFIG 失败 0x%x", (unsigned)st);
    }
    BOOLEAN dscp = TRUE;
    QUIC_STATUS st2 = g_mq->SetParam(NULL, QUIC_PARAM_GLOBAL_DATAPATH_DSCP_RECV_ENABLED,
                                     sizeof(dscp), &dscp);
    if (st2) msq_log("wine workaround: DATAPATH_DSCP_RECV_ENABLED 失败 0x%x", (unsigned)st2);
}

static int msq_init(void) {
    if (g_init) return 0;
    /* M531：msquic.dll 运行期动态加载（LoadLibrary + GetProcAddress），不再静态链导入库 ——
       否则每一个 Windows 产物（哪怕从不碰 QUIC）都硬依赖 msquic.dll，没带 dll 就整个 exe
       起不来。契约不变：只在真用 QUIC/H3 时才加载；缺 dll ⇒ 响亮报错（不静默）。 */
    if (!g_msq_dll) g_msq_dll = LoadLibraryA("msquic.dll");
    if (!g_msq_dll) {
        msq_log("msquic.dll 未找到（把 msquic.dll 放到 exe 同目录）");
        return -1;
    }
    px_msq_open_fn open_fn = (px_msq_open_fn)(void *)GetProcAddress(g_msq_dll, "MsQuicOpenVersion");
    if (!open_fn) {
        msq_log("msquic.dll 缺 MsQuicOpenVersion 导出（版本不符？）");
        return -1;
    }
    QUIC_STATUS st = open_fn(QUIC_API_VERSION_2, (const void **)&g_mq);
    if (st != 0 || !g_mq) {
        msq_log("MsQuicOpenVersion 失败 0x%x", (unsigned)st);
        g_mq = NULL;
        return -1;
    }
    msq_wine_workaround();
    QUIC_REGISTRATION_CONFIG rc;
    rc.AppName = "puxian";
    rc.ExecutionProfile = QUIC_EXECUTION_PROFILE_LOW_LATENCY;
    st = g_mq->RegistrationOpen(&rc, &g_reg);
    if (st != 0) {
        msq_log("RegistrationOpen 失败 0x%x", (unsigned)st);
        g_reg = NULL;
        return -1;
    }
    g_init = 1;
    return 0;
}

/* ===================== 自签证书（mbedtls，P-256 ECDSA） ===================== */
/* msquic 的 QUIC_CREDENTIAL_TYPE_CERTIFICATE_FILE 只收 PEM 文件路径 ⇒ 写临时文件。
   返回 0 成功（cert_path/key_path 填好）；失败 -1。 */
static int msq_gen_selfsigned(char *cert_path, size_t cn, char *key_path, size_t kn) {
    const char *tmp = getenv("TEMP");
    if (!tmp || !*tmp) tmp = getenv("TMP");
    if (!tmp || !*tmp) tmp = ".";
    static int seq = 0;
    int n = ++seq;
    snprintf(cert_path, cn, "%s\\pxmsq-%lu-%d-cert.pem", tmp, (unsigned long)GetCurrentProcessId(), n);
    snprintf(key_path, kn, "%s\\pxmsq-%lu-%d-key.pem", tmp, (unsigned long)GetCurrentProcessId(), n);

    int rc = -1;
    mbedtls_pk_context key;
    mbedtls_x509write_cert crt;
    mbedtls_ctr_drbg_context drbg;
    mbedtls_entropy_context ent;
    mbedtls_pk_init(&key);
    mbedtls_x509write_crt_init(&crt);
    mbedtls_ctr_drbg_init(&drbg);
    mbedtls_entropy_init(&ent);
    unsigned char buf[4096];
    unsigned char serial[8];

    const char *pers = "puxian-msquic";
    if (mbedtls_ctr_drbg_seed(&drbg, mbedtls_entropy_func, &ent,
                              (const unsigned char *)pers, strlen(pers)) != 0) goto out;
    if (mbedtls_pk_setup(&key, mbedtls_pk_info_from_type(MBEDTLS_PK_ECKEY)) != 0) goto out;
    if (mbedtls_ecp_gen_key(MBEDTLS_ECP_DP_SECP256R1, mbedtls_pk_ec(key),
                            mbedtls_ctr_drbg_random, &drbg) != 0) goto out;

    mbedtls_x509write_crt_set_version(&crt, MBEDTLS_X509_CRT_VERSION_3);
    mbedtls_x509write_crt_set_md_alg(&crt, MBEDTLS_MD_SHA256);
    if (mbedtls_ctr_drbg_random(&drbg, serial, sizeof(serial)) != 0) goto out;
    serial[0] &= 0x7f;
    if (serial[0] == 0) serial[0] = 1;
    if (mbedtls_x509write_crt_set_serial_raw(&crt, serial, sizeof(serial)) != 0) goto out;
    if (mbedtls_x509write_crt_set_validity(&crt, "20260101000000", "20360101000000") != 0) goto out;
    if (mbedtls_x509write_crt_set_subject_name(&crt, "CN=puxian-quic") != 0) goto out;
    if (mbedtls_x509write_crt_set_issuer_name(&crt, "CN=puxian-quic") != 0) goto out;
    mbedtls_x509write_crt_set_subject_key(&crt, &key);
    mbedtls_x509write_crt_set_issuer_key(&crt, &key);
    if (mbedtls_x509write_crt_set_basic_constraints(&crt, 0, -1) != 0) goto out;
    if (mbedtls_x509write_crt_set_subject_key_identifier(&crt) != 0) goto out;
    if (mbedtls_x509write_crt_set_authority_key_identifier(&crt) != 0) goto out;

    {
        /* mbedtls 3.6：PEM 写出成功返回 0（字符串含 NUL 写到 buf 起始）—— 不是长度 */
        int ret = mbedtls_x509write_crt_pem(&crt, buf, sizeof(buf),
                                            mbedtls_ctr_drbg_random, &drbg);
        if (ret != 0) { msq_log("自签证书 PEM 写出失败（mbedtls %d）", ret); goto out; }
        size_t len = strlen((const char *)buf);
        FILE *f = fopen(cert_path, "wb");
        if (!f) { msq_log("写证书文件失败: %s", cert_path); goto out; }
        fwrite(buf, 1, len, f);
        fclose(f);
    }
    {
        int ret = mbedtls_pk_write_key_pem(&key, buf, sizeof(buf));
        if (ret != 0) { msq_log("自签私钥 PEM 写出失败（mbedtls %d）", ret); goto out; }
        size_t len = strlen((const char *)buf);
        FILE *f = fopen(key_path, "wb");
        if (!f) { msq_log("写私钥文件失败: %s", key_path); goto out; }
        fwrite(buf, 1, len, f);
        fclose(f);
    }
    rc = 0;
out:
    mbedtls_x509write_crt_free(&crt);
    mbedtls_pk_free(&key);
    mbedtls_ctr_drbg_free(&drbg);
    mbedtls_entropy_free(&ent);
    return rc;
}

/* ===================== 流：回调 / 发送 / 释放 ===================== */
typedef struct msq_snd {
    QUIC_BUFFER qb;
    uint8_t    *mem;
} msq_snd;

static void msq_stream_free(msq_stream *s);

static int msq_dbg_on(void) {
    static int v = -1;
    if (v < 0) { const char *e = getenv("PX_MSQ_DEBUG"); v = (e && *e && e[0] != '0') ? 1 : 0; }
    return v;
}

static QUIC_STATUS QUIC_API msq_stream_cb(HQUIC Stream, void *Ctx, QUIC_STREAM_EVENT *Ev) {
    msq_stream *s = (msq_stream *)Ctx;
    /* 本地开流：StreamOpen 时 Context 还是 NULL（sid 要 StreamStart 之后才拿得到）——
       这期间（START_COMPLETE 等）的事件直接忽略 */
    if (!s) return QUIC_STATUS_SUCCESS;
    if (msq_dbg_on()) msq_log("stream %lld event %d", (long long)s->sid, (int)Ev->Type);
    switch (Ev->Type) {
    case QUIC_STREAM_EVENT_RECEIVE: {
        pthread_mutex_lock(&g_mu);
        if (s->used) {
            for (uint32_t i = 0; i < Ev->RECEIVE.BufferCount; i++) {
                const uint8_t *b = Ev->RECEIVE.Buffers[i].Buffer;
                uint32_t n = Ev->RECEIVE.Buffers[i].Length;
                if (n == 0) continue;
                if (s->len >= MSQ_RXBUF_MAX) continue;      /* 超上限：丢弃（同 ngtcp2 4MB 口径） */
                if (s->len + n > MSQ_RXBUF_MAX) n = (uint32_t)(MSQ_RXBUF_MAX - s->len);
                if (s->len + n > s->cap) {
                    size_t nc = s->cap ? s->cap : 4096;
                    while (nc < s->len + n) nc *= 2;
                    uint8_t *nb = (uint8_t *)realloc(s->buf, nc);
                    if (!nb) { msq_log("流 %lld 接收缓冲 realloc 失败（丢弃 %u 字节）",
                                       (long long)s->sid, n); continue; }
                    s->buf = nb; s->cap = nc;
                }
                memcpy(s->buf + s->len, b, n);
                s->len += n;
            }
            if (Ev->RECEIVE.Flags & QUIC_RECEIVE_FLAG_FIN) s->fin = 1;
            pthread_cond_broadcast(&g_cv);
        }
        pthread_mutex_unlock(&g_mu);
        g_mq->StreamReceiveComplete(Stream, Ev->RECEIVE.TotalBufferLength);
        break; }
    case QUIC_STREAM_EVENT_SEND_COMPLETE: {
        void *ctx = Ev->SEND_COMPLETE.ClientContext;
        if (ctx) free(ctx);          /* msq_snd（含数据拷贝，一次 malloc） */
        /* msquic 的 SEND_COMPLETE = 该发送已完成（已确认）⇒ 关连接前等的就是这个 */
        if (s->owner) {
            pthread_mutex_lock(&g_mu);
            if (s->owner->used && s->owner->pending_sends > 0) {
                s->owner->pending_sends--;
                pthread_cond_broadcast(&g_cv);
            }
            pthread_mutex_unlock(&g_mu);
        }
        break; }
    case QUIC_STREAM_EVENT_PEER_SEND_SHUTDOWN:
    case QUIC_STREAM_EVENT_PEER_SEND_ABORTED: {
        pthread_mutex_lock(&g_mu);
        if (s->used) { s->fin = 1; pthread_cond_broadcast(&g_cv); }
        pthread_mutex_unlock(&g_mu);
        break; }
    case QUIC_STREAM_EVENT_SHUTDOWN_COMPLETE: {
        int free_now = 0;
        pthread_mutex_lock(&g_mu);
        if (s->used && !s->dying) {
            s->shut = 1;
            pthread_cond_broadcast(&g_cv);
            free_now = (s->len == 0);     /* 数据已读空 ⇒ 槽位可回收 */
        }
        pthread_mutex_unlock(&g_mu);
        if (free_now) msq_stream_free(s);
        break; }
    default: break;
    }
    return QUIC_STATUS_SUCCESS;
}

/* 释放流槽：先 StreamClose（无锁；返回后不再有该流回调）→ 再清槽（有锁） */
static void msq_stream_free(msq_stream *s) {
    HQUIC h;
    pthread_mutex_lock(&g_mu);
    if (!s->used || s->dying) { pthread_mutex_unlock(&g_mu); return; }
    s->dying = 1;
    h = s->h; s->h = NULL;
    pthread_mutex_unlock(&g_mu);
    if (h) g_mq->StreamClose(h);
    pthread_mutex_lock(&g_mu);
    if (s->buf) free(s->buf);
    memset(s, 0, sizeof(*s));
    pthread_mutex_unlock(&g_mu);
}

/* 写流：len==0 && fin → 空 FIN（GRACEFUL）；其余 StreamSend（各自 malloc，SEND_COMPLETE 释放） */
static int64_t msq_stream_send(msq_stream *s, HQUIC h, const uint8_t *data, size_t len, int fin) {
    if (!h) return -1;
    /* 负控钩子（门 m530_win_quic：「msquic 后端故意写错一处 ⇒ 端到端必红」）：
       PX_MSQ_SENDFAIL=1 ⇒ 所有流发送恒失败（等价「后端的发送路径被写坏」） */
    {
        static int neg = -1;
        if (neg < 0) { const char *e = getenv("PX_MSQ_SENDFAIL"); neg = (e && *e && e[0] != '0') ? 1 : 0; }
        if (neg) return -1;
    }
    if (len == 0) {
        if (!fin) return 0;
        QUIC_STATUS st = g_mq->StreamShutdown(h, QUIC_STREAM_SHUTDOWN_FLAG_GRACEFUL, 0);
        if (!msq_qok(st)) { msq_log("StreamShutdown(GRACEFUL) 失败 0x%x（sid=%lld）", (unsigned)st, (long long)s->sid); return -1; }
        pthread_mutex_lock(&g_mu);
        if (s->used) s->fin_sent = 1;
        pthread_mutex_unlock(&g_mu);
        return 0;
    }
    msq_snd *sd = (msq_snd *)malloc(sizeof(msq_snd) + len);
    if (!sd) return -1;
    sd->mem = (uint8_t *)(sd + 1);
    memcpy(sd->mem, data, len);
    sd->qb.Buffer = sd->mem;
    sd->qb.Length = (uint32_t)len;
    QUIC_SEND_FLAGS fl = fin ? QUIC_SEND_FLAG_FIN : QUIC_SEND_FLAG_NONE;
    QUIC_STATUS st = g_mq->StreamSend(h, &sd->qb, 1, fl, sd);
    if (!msq_qok(st)) {
        free(sd);
        msq_log("StreamSend 失败 0x%x（sid=%lld len=%zu）", (unsigned)st, (long long)s->sid, len);
        return -1;
    }
    if (s->owner) {
        pthread_mutex_lock(&g_mu);
        if (s->owner->used) {
            s->owner->pending_sends++;
            if (fin) s->fin_sent = 1;
        }
        pthread_mutex_unlock(&g_mu);
    }
    return (int64_t)len;
}

/* 本地开流（bidi/uni）：StreamOpen → 取 id → 入槽 → StreamStart（S0 坑 3：先 Start 后 Send） */
static int64_t msq_stream_open_impl(int64_t cid, int uni) {
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(cid);
    if (!c || !c->hs_done || c->closing) { pthread_mutex_unlock(&g_mu); return -1; }
    HQUIC ch = c->h;
    pthread_mutex_unlock(&g_mu);

    HQUIC sh = NULL;
    QUIC_STREAM_OPEN_FLAGS of = uni ? QUIC_STREAM_OPEN_FLAG_UNIDIRECTIONAL
                                    : QUIC_STREAM_OPEN_FLAG_NONE;
    QUIC_STATUS st = g_mq->StreamOpen(ch, of, msq_stream_cb, NULL, &sh);
    if (!msq_qok(st)) { msq_log("StreamOpen 失败 0x%x（conn=%lld）", (unsigned)st, (long long)cid); return -1; }
    /* 先 StreamStart 再取 STREAM_ID：msquic 在 Start 时才给本地流分配 id
       （Start 前 GetParam(STREAM_ID) 报 0x8007139f ERROR_INVALID_STATE）；S0 坑 3 也要求先 Start 后 Send */
    st = g_mq->StreamStart(sh, QUIC_STREAM_START_FLAG_NONE);
    if (!msq_qok(st)) {
        msq_log("StreamStart 失败 0x%x（conn=%lld）", (unsigned)st, (long long)cid);
        g_mq->StreamClose(sh);
        return -1;
    }
    QUIC_UINT62 sid64 = 0;
    uint32_t slen = sizeof(sid64);
    st = g_mq->GetParam(sh, QUIC_PARAM_STREAM_ID, &slen, &sid64);
    if (st) { msq_log("GetParam(STREAM_ID) 失败 0x%x", (unsigned)st); g_mq->StreamClose(sh); return -1; }

    pthread_mutex_lock(&g_mu);
    c = msq_conn_get_locked(cid);
    msq_stream *s = (c && !c->closing) ? msq_stream_new_locked(c, (int64_t)sid64, uni) : NULL;
    if (s) {
        s->h = sh;
        g_mq->SetCallbackHandler(sh, (void *)msq_stream_cb, s);
    }
    pthread_mutex_unlock(&g_mu);
    if (!s) { msq_log("流槽满（上限 %d，conn=%lld）", MSQ_STREAMS, (long long)cid); g_mq->StreamClose(sh); return -1; }
    return (int64_t)sid64;
}

static int64_t msq_default_stream_locked(msq_conn *c) {
    int64_t best = -1;
    for (int i = 0; i < MSQ_STREAMS; i++) {
        if (!c->st[i].used || c->st[i].dying) continue;
        if (best < 0 || c->st[i].sid < best) best = c->st[i].sid;
    }
    return best;
}

/* ===================== 连接回调 ===================== */
static QUIC_STATUS QUIC_API msq_conn_cb(HQUIC Conn, void *Ctx, QUIC_CONNECTION_EVENT *Ev) {
    int64_t cid = (int64_t)(intptr_t)Ctx;
    switch (Ev->Type) {
    case QUIC_CONNECTION_EVENT_CONNECTED: {
        char peer[64] = "";
        QUIC_ADDR a; uint32_t alen = sizeof(a);
        if (g_mq->GetParam(Conn, QUIC_PARAM_CONN_REMOTE_ADDRESS, &alen, &a) == 0)
            msq_addr_str(&a, peer, sizeof(peer));
        pthread_mutex_lock(&g_mu);
        msq_conn *c = msq_conn_get_locked(cid);
        if (c) {
            c->hs_done = 1;
            c->resumed = Ev->CONNECTED.SessionResumed ? 1 : 0;
            if (peer[0]) snprintf(c->peer, sizeof(c->peer), "%s", peer);
            pthread_cond_broadcast(&g_cv);
        }
        pthread_mutex_unlock(&g_mu);
        break; }
    case QUIC_CONNECTION_EVENT_PEER_STREAM_STARTED: {
        HQUIC sh = Ev->PEER_STREAM_STARTED.Stream;
        int uni = (Ev->PEER_STREAM_STARTED.Flags & QUIC_STREAM_OPEN_FLAG_UNIDIRECTIONAL) ? 1 : 0;
        QUIC_UINT62 sid64 = 0;
        uint32_t slen = sizeof(sid64);
        if (g_mq->GetParam(sh, QUIC_PARAM_STREAM_ID, &slen, &sid64) != 0) break;
        pthread_mutex_lock(&g_mu);
        msq_conn *c = msq_conn_get_locked(cid);
        msq_stream *s = c ? msq_stream_new_locked(c, (int64_t)sid64, uni) : NULL;
        if (s) { s->h = sh; g_mq->SetCallbackHandler(sh, (void *)msq_stream_cb, s); }
        pthread_cond_broadcast(&g_cv);
        pthread_mutex_unlock(&g_mu);
        if (!s) {
            msq_log("对端开流但流槽满（conn=%lld sid=%lld）—— ABORT 该流", (long long)cid, (long long)sid64);
            g_mq->StreamShutdown(sh, QUIC_STREAM_SHUTDOWN_FLAG_ABORT, 0);
        }
        break; }
    case QUIC_CONNECTION_EVENT_SHUTDOWN_INITIATED_BY_TRANSPORT:
        msq_log("conn %lld 被传输层关闭: status=0x%x err=0x%llx", (long long)cid,
                (unsigned)Ev->SHUTDOWN_INITIATED_BY_TRANSPORT.Status,
                (unsigned long long)Ev->SHUTDOWN_INITIATED_BY_TRANSPORT.ErrorCode);
        /* fallthrough */
    case QUIC_CONNECTION_EVENT_SHUTDOWN_INITIATED_BY_PEER:
    case QUIC_CONNECTION_EVENT_SHUTDOWN_COMPLETE: {
        pthread_mutex_lock(&g_mu);
        msq_conn *c = msq_conn_get_locked(cid);
        if (c && !c->peer_closed) {
            c->peer_closed = 1;
            if (Ev->Type == QUIC_CONNECTION_EVENT_SHUTDOWN_COMPLETE) g_peer_closed_cnt++;
            pthread_cond_broadcast(&g_cv);
        }
        pthread_mutex_unlock(&g_mu);
        break; }
    case QUIC_CONNECTION_EVENT_RESUMPTION_TICKET_RECEIVED: {
        pthread_mutex_lock(&g_mu);
        msq_conn *c = msq_conn_get_locked(cid);
        if (c) {
            uint32_t tl = Ev->RESUMPTION_TICKET_RECEIVED.ResumptionTicketLength;
            const uint8_t *tb = Ev->RESUMPTION_TICKET_RECEIVED.ResumptionTicket;
            if (c->ticket) { free(c->ticket); c->ticket = NULL; c->ticket_len = 0; }
            if (tl > 0 && tb) {
                c->ticket = (uint8_t *)malloc(tl);
                if (c->ticket) { memcpy(c->ticket, tb, tl); c->ticket_len = tl; }
            }
            c->ticket_seen = 1;
            pthread_cond_broadcast(&g_cv);
        }
        pthread_mutex_unlock(&g_mu);
        break; }
    default: break;
    }
    return QUIC_STATUS_SUCCESS;
}

/* ===================== 连接 teardown（内部） ===================== */
/* 顺序：各流 StreamClose → ConnectionShutdown(发 CONNECTION_CLOSE) → ConnectionClose
   → ConfigurationClose → recycle 钩子 → 清槽。msquic 的 Close 返回后不再有回调 ⇒ 槽位安全。 */
static void msq_conn_teardown(int64_t cid) {
    if (cid < 1 || cid > MSQ_CONNS) return;
    msq_conn *c = &g_conn[cid - 1];
    HQUIC shs[MSQ_STREAMS];
    int nsh = 0;
    pthread_mutex_lock(&g_mu);
    if (!c->used) { pthread_mutex_unlock(&g_mu); return; }
    if (msq_dbg_on()) msq_log("teardown %lld: pending_sends=%d", (long long)cid, c->pending_sends);
    c->closing = 1;
    /* 先等在途发送落地 —— 不能刚 StreamSend 完就 CONNECTION_CLOSE：
       实测（m530_win_quic 门，wine 10.0）立刻关连接 ⇒ 响应数据被掐，客户端 h3_client_read_response 超时。
       msquic 的 SEND_COMPLETE 只说明「发送完成」（缓冲可复用），**不等于对端已收**；
       有 FIN 的流还要等 SHUTDOWN_COMPLETE（= 发送侧 FIN 已确认）。与 ngtcp2 后端的差别：
       那边 writev_stream 是同步发到 socket 的，这里 StreamSend 只是入队。 */
    {
        int64_t dl = msq_now_ms() + 3000;
        for (;;) {
            int fw = 0, pend = c->pending_sends;
            for (int i = 0; i < MSQ_STREAMS; i++)
                if (c->st[i].used && c->st[i].fin_sent && !c->st[i].shut) fw++;
            if (fw == 0 && pend == 0) break;
            int64_t remain = dl - msq_now_ms();
            if (remain <= 0) {
                msq_log("conn %lld close：等发送落地超时（pending_sends=%d · 待 FIN 确认流 %d）",
                        (long long)cid, pend, fw);
                break;
            }
            msq_wait_locked((int)(remain > 50 ? 50 : remain));
        }
    }
    c->peer_closed = 1;
    for (int i = 0; i < MSQ_STREAMS; i++) {
        if (c->st[i].used && c->st[i].h) {
            shs[nsh++] = c->st[i].h;
            c->st[i].h = NULL;
        }
        c->st[i].dying = 1;
    }
    HQUIC h = c->h, cfg = c->cfg;
    c->h = NULL; c->cfg = NULL;
    pthread_cond_broadcast(&g_cv);
    pthread_mutex_unlock(&g_mu);

    for (int i = 0; i < nsh; i++) g_mq->StreamClose(shs[i]);
    if (h) {
        g_mq->ConnectionShutdown(h, QUIC_CONNECTION_SHUTDOWN_FLAG_NONE, 0);
        g_mq->ConnectionClose(h);
    }
    if (cfg) g_mq->ConfigurationClose(cfg);

    pthread_mutex_lock(&g_mu);
    for (int i = 0; i < MSQ_STREAMS; i++) {
        if (c->st[i].buf) free(c->st[i].buf);
        memset(&c->st[i], 0, sizeof(c->st[i]));
    }
    if (c->ticket) { free(c->ticket); c->ticket = NULL; c->ticket_len = 0; }
    if (g_recycle_cb) g_recycle_cb(cid);      /* M225：槽位复用前清 h3 会话状态 */
    memset(c, 0, sizeof(*c));                 /* used=0 → 可复用 */
    pthread_mutex_unlock(&g_mu);
}

/* ===================== 托管连接的连接线程 ===================== */
static void msq_echo_cb(int64_t conn, void *ud) {
    (void)ud;
    int idle = 0;
    while (idle < 3) {
        int64_t sid = px_quic_raw_poll(conn, 2000);
        if (sid < 0) { idle++; continue; }
        idle = 0;
        uint8_t buf[16384];
        for (;;) {
            int64_t got = px_quic_raw_recv_on(conn, sid, buf, (int)sizeof(buf), 100);
            if (got <= 0) break;
            px_quic_raw_send_on(conn, sid, buf, (int)got, 0);
        }
    }
}

static void *msq_conn_thread(void *arg) {
    int64_t cid = (int64_t)(intptr_t)arg;
    px_gc_thread_enter();                 /* 本线程要触碰普贤对象（conn_cb 里） */
    msq_conn *c = &g_conn[cid - 1];
    int64_t deadline = msq_now_ms() + 10000;
    int ok = 0;
    px_quic_conn_cb cb = NULL;
    void *ud = NULL;
    pthread_mutex_lock(&g_mu);
    for (;;) {
        if (!c->used || c->closing) break;
        if (c->hs_done) { ok = 1; break; }
        if (c->peer_closed) break;
        int64_t remain = deadline - msq_now_ms();
        if (remain <= 0) break;
        msq_wait_locked((int)(remain > 100 ? 100 : remain));
    }
    if (ok) { cb = c->cb; ud = c->ud; }
    pthread_mutex_unlock(&g_mu);
    if (ok) {
        if (cb) cb(cid, ud);
        else msq_echo_cb(cid, ud);
    }
    msq_conn_teardown(cid);
    px_gc_thread_leave();
    return NULL;
}

/* ===================== listener ===================== */
static const char *g_alpn_list[MSQ_ALPN_N] = { "h3", "puxian", "h3-29" };

static QUIC_STATUS QUIC_API msq_listener_cb(HQUIC Listener, void *Ctx, QUIC_LISTENER_EVENT *Ev) {
    (void)Listener;
    int64_t lid = (int64_t)(intptr_t)Ctx;
    if (Ev->Type != QUIC_LISTENER_EVENT_NEW_CONNECTION) return QUIC_STATUS_SUCCESS;
    HQUIC ch = Ev->NEW_CONNECTION.Connection;

    pthread_mutex_lock(&g_mu);
    msq_listener *ql = msq_lis_get_locked(lid);
    if (!ql || ql->stopped) {
        pthread_mutex_unlock(&g_mu);
        g_mq->ConnectionShutdown(ch, QUIC_CONNECTION_SHUTDOWN_FLAG_NONE, 0);
        return QUIC_STATUS_SUCCESS;
    }
    int managed = ql->managed;
    int64_t cid = msq_alloc_conn_locked(managed ? (int)lid : 0, ql->cb, ql->ud);
    if (cid < 0) {
        pthread_mutex_unlock(&g_mu);
        g_mq->ConnectionShutdown(ch, QUIC_CONNECTION_SHUTDOWN_FLAG_NONE, 0);
        return QUIC_STATUS_SUCCESS;
    }
    msq_conn *c = &g_conn[cid - 1];
    c->h = ch;
    HQUIC cfg = ql->cfg;
    int max_bidi = ql->max_client_bidi;
    pthread_mutex_unlock(&g_mu);

    g_mq->SetCallbackHandler(ch, (void *)msq_conn_cb, (void *)(intptr_t)cid);
    if (max_bidi > 0) {   /* quic_set_max_client_streams 覆盖（未设 → 用 Configuration 里的 16） */
        QUIC_SETTINGS s2; memset(&s2, 0, sizeof(s2));
        s2.PeerBidiStreamCount = (uint16_t)max_bidi;
        s2.IsSet.PeerBidiStreamCount = TRUE;
        g_mq->SetParam(ch, QUIC_PARAM_CONN_SETTINGS, sizeof(s2), &s2);
    }
    QUIC_STATUS st = g_mq->ConnectionSetConfiguration(ch, cfg);
    if (!msq_qok(st)) {
        msq_log("ConnectionSetConfiguration 失败 0x%x（conn=%lld）", (unsigned)st, (long long)cid);
        msq_conn_teardown(cid);
        return QUIC_STATUS_SUCCESS;
    }

    if (managed) {
        pthread_t t;
        if (pthread_create(&t, NULL, msq_conn_thread, (void *)(intptr_t)cid) != 0) {
            msq_log("连接线程创建失败（conn=%lld）—— 立即拆连接（不泄漏槽）", (long long)cid);
            msq_conn_teardown(cid);
        } else {
            pthread_detach(t);
        }
    } else {
        pthread_mutex_lock(&g_mu);
        ql = msq_lis_get_locked(lid);
        if (ql && !ql->stopped && ql->qn < MSQ_ACCEPT_Q) {
            ql->q[ql->qn++] = cid;
            pthread_cond_broadcast(&g_cv);
        } else {
            pthread_mutex_unlock(&g_mu);
            msq_conn_teardown(cid);
            return QUIC_STATUS_SUCCESS;
        }
        pthread_mutex_unlock(&g_mu);
    }
    return QUIC_STATUS_SUCCESS;
}

/* 打开 listener（port；cert/key 空 → 自签临时 PEM；managed=1 → 托管每连接线程） */
static int64_t msq_listener_open(int port, const char *cert, const char *key,
                                 int managed, px_quic_conn_cb cb, void *ud) {
    if (msq_init() != 0) return -1;
    if (port < 1 || port > 65535) return -1;

    char gen_cert[512] = "", gen_key[512] = "";
    const char *cf = (cert && *cert) ? cert : NULL;
    const char *kf = (key && *key) ? key : NULL;
    int generated = 0;
    if (!cf || !kf) {
        if (msq_gen_selfsigned(gen_cert, sizeof(gen_cert), gen_key, sizeof(gen_key)) != 0) {
            msq_log("自签证书生成失败 —— listener 起不来（port=%d）", port);
            return -1;
        }
        cf = gen_cert; kf = gen_key; generated = 1;
    }

    QUIC_BUFFER alpn[MSQ_ALPN_N];
    for (int i = 0; i < MSQ_ALPN_N; i++) {
        alpn[i].Buffer = (uint8_t *)g_alpn_list[i];
        alpn[i].Length = (uint32_t)strlen(g_alpn_list[i]);
    }

    QUIC_SETTINGS st;
    memset(&st, 0, sizeof(st));
    st.IdleTimeoutMs = 30000; st.IsSet.IdleTimeoutMs = TRUE;
    st.HandshakeIdleTimeoutMs = 10000; st.IsSet.HandshakeIdleTimeoutMs = TRUE;
    /* S0 坑 1：不设 PeerBidiStreamCount 默认 0 ⇒ 永远收不到 PEER_STREAM_STARTED */
    st.PeerBidiStreamCount = 16; st.IsSet.PeerBidiStreamCount = TRUE;
    st.PeerUnidiStreamCount = 8; st.IsSet.PeerUnidiStreamCount = TRUE;

    HQUIC cfg = NULL;
    QUIC_STATUS qs = g_mq->ConfigurationOpen(g_reg, alpn, MSQ_ALPN_N, &st, sizeof(st), NULL, &cfg);
    if (qs) { msq_log("ConfigurationOpen 失败 0x%x", (unsigned)qs); goto fail; }

    QUIC_CERTIFICATE_FILE cfile;
    cfile.PrivateKeyFile = kf;
    cfile.CertificateFile = cf;
    QUIC_CREDENTIAL_CONFIG cred;
    memset(&cred, 0, sizeof(cred));
    cred.Type = QUIC_CREDENTIAL_TYPE_CERTIFICATE_FILE;
    cred.Flags = QUIC_CREDENTIAL_FLAG_NONE;
    cred.CertificateFile = &cfile;
    qs = g_mq->ConfigurationLoadCredential(cfg, &cred);
    if (qs) {
        msq_log("ConfigurationLoadCredential 失败 0x%x（cert=%s key=%s）", (unsigned)qs, cf, kf);
        g_mq->ConfigurationClose(cfg);
        goto fail;
    }

    int64_t lid = -1;
    pthread_mutex_lock(&g_mu);
    for (int i = 0; i < MSQ_LISTENERS; i++) {
        if (!g_lis[i].used) {
            memset(&g_lis[i], 0, sizeof(g_lis[i]));
            g_lis[i].used = 1;
            g_lis[i].port = port;
            g_lis[i].managed = managed;
            g_lis[i].cb = cb;
            g_lis[i].ud = ud;
            lid = i + 1;
            break;
        }
    }
    pthread_mutex_unlock(&g_mu);
    if (lid < 0) { msq_log("listener 槽满（上限 %d）", MSQ_LISTENERS); g_mq->ConfigurationClose(cfg); goto fail; }

    HQUIC lh = NULL;
    qs = g_mq->ListenerOpen(g_reg, msq_listener_cb, (void *)(intptr_t)lid, &lh);
    if (qs) { msq_log("ListenerOpen 失败 0x%x", (unsigned)qs); g_mq->ConfigurationClose(cfg); goto fail_slot; }

    QUIC_ADDR addr;
    memset(&addr, 0, sizeof(addr));
    addr.Ipv4.sin_family = AF_INET;
    addr.Ipv4.sin_port = htons((uint16_t)port);
    addr.Ipv4.sin_addr.s_addr = htonl(INADDR_ANY);
    qs = g_mq->ListenerStart(lh, alpn, MSQ_ALPN_N, &addr);
    if (qs) {
        msq_log("ListenerStart 失败 0x%x（port=%d —— 端口被占？）", (unsigned)qs, port);
        g_mq->ListenerClose(lh);
        g_mq->ConfigurationClose(cfg);
        goto fail_slot;
    }
    pthread_mutex_lock(&g_mu);
    g_lis[lid - 1].h = lh;
    g_lis[lid - 1].cfg = cfg;
    pthread_mutex_unlock(&g_mu);
    /* 自签临时文件：ConfigurationLoadCredential 已把 PEM 读进内存 ⇒ 删掉不占 temp */
    if (generated) { DeleteFileA(gen_cert); DeleteFileA(gen_key); }
    return lid;

fail_slot:
    pthread_mutex_lock(&g_mu);
    memset(&g_lis[lid - 1], 0, sizeof(g_lis[lid - 1]));
    pthread_mutex_unlock(&g_mu);
fail:
    if (generated) { DeleteFileA(gen_cert); DeleteFileA(gen_key); }
    return -1;
}

/* ===================== 阻塞桥：对外接口 ===================== */

int64_t px_quic_raw_listen(int port) {
    return msq_listener_open(port, NULL, NULL, 0, NULL, NULL);
}

int64_t px_quic_raw_accept(int64_t listener, int timeout_ms) {
    if (listener < 1) return -1;
    int64_t deadline = msq_now_ms() + (timeout_ms < 0 ? 0 : timeout_ms);
    int64_t cid = -1;
    pthread_mutex_lock(&g_mu);
    for (;;) {
        msq_listener *ql = msq_lis_get_locked(listener);
        if (!ql) { pthread_mutex_unlock(&g_mu); return -1; }
        if (ql->qn > 0) {
            cid = ql->q[0];
            memmove(&ql->q[0], &ql->q[1], (size_t)(ql->qn - 1) * sizeof(int64_t));
            ql->qn--;
            break;
        }
        if (ql->stopped) { pthread_mutex_unlock(&g_mu); return -1; }
        int64_t remain = deadline - msq_now_ms();
        if (remain <= 0) { pthread_mutex_unlock(&g_mu); return -1; }
        msq_wait_locked((int)(remain > 100 ? 100 : remain));
    }
    /* 等握手完成（ngtcp2 accept 返回时握手已完成 —— 语义对齐） */
    for (;;) {
        msq_conn *c = msq_conn_get_locked(cid);
        if (!c || c->closing) { pthread_mutex_unlock(&g_mu); return -1; }
        if (c->hs_done) break;
        if (c->peer_closed) { pthread_mutex_unlock(&g_mu); return -1; }
        int64_t remain = deadline - msq_now_ms();
        if (remain <= 0) { pthread_mutex_unlock(&g_mu); return -1; }
        msq_wait_locked((int)(remain > 100 ? 100 : remain));
    }
    pthread_mutex_unlock(&g_mu);
    return cid;
}

/* hex decode（session 票据传输用）；返回字节数或 -1 */
static int msq_unhex(const char *in, size_t len, uint8_t *out) {
    if (len % 2) return -1;
    for (size_t i = 0; i < len; i += 2) {
        int hi = -1, lo = -1;
        char a = in[i], b = in[i + 1];
        if (a >= '0' && a <= '9') hi = a - '0';
        else if (a >= 'a' && a <= 'f') hi = a - 'a' + 10;
        else if (a >= 'A' && a <= 'F') hi = a - 'A' + 10;
        if (b >= '0' && b <= '9') lo = b - '0';
        else if (b >= 'a' && b <= 'f') lo = b - 'a' + 10;
        else if (b >= 'A' && b <= 'F') lo = b - 'A' + 10;
        if (hi < 0 || lo < 0) return -1;
        out[i / 2] = (uint8_t)((hi << 4) | lo);
    }
    return (int)(len / 2);
}

static int64_t msq_connect_impl(const char *ip, int port, const char *alpn, const char *sess_hex) {
    if (msq_init() != 0) return -1;
    if (!ip || !*ip || port < 1 || port > 65535) return -1;
    const char *proto = (alpn && *alpn) ? alpn : "h3";

    QUIC_BUFFER ab;
    ab.Buffer = (uint8_t *)proto;
    ab.Length = (uint32_t)strlen(proto);
    QUIC_SETTINGS st;
    memset(&st, 0, sizeof(st));
    st.IdleTimeoutMs = 30000; st.IsSet.IdleTimeoutMs = TRUE;
    st.HandshakeIdleTimeoutMs = 10000; st.IsSet.HandshakeIdleTimeoutMs = TRUE;
    st.PeerBidiStreamCount = 16; st.IsSet.PeerBidiStreamCount = TRUE;
    st.PeerUnidiStreamCount = 8; st.IsSet.PeerUnidiStreamCount = TRUE;

    HQUIC cfg = NULL;
    QUIC_STATUS qs = g_mq->ConfigurationOpen(g_reg, &ab, 1, &st, sizeof(st), NULL, &cfg);
    if (qs) { msq_log("客户端 ConfigurationOpen 失败 0x%x", (unsigned)qs); return -1; }
    QUIC_CREDENTIAL_CONFIG cred;
    memset(&cred, 0, sizeof(cred));
    cred.Type = QUIC_CREDENTIAL_TYPE_NONE;
    cred.Flags = QUIC_CREDENTIAL_FLAG_CLIENT | QUIC_CREDENTIAL_FLAG_NO_CERTIFICATE_VALIDATION;
    qs = g_mq->ConfigurationLoadCredential(cfg, &cred);
    if (qs) { msq_log("客户端 ConfigurationLoadCredential 失败 0x%x", (unsigned)qs); g_mq->ConfigurationClose(cfg); return -1; }

    pthread_mutex_lock(&g_mu);
    int64_t cid = msq_alloc_conn_locked(0, NULL, NULL);
    pthread_mutex_unlock(&g_mu);
    if (cid < 0) { g_mq->ConfigurationClose(cfg); return -1; }

    HQUIC ch = NULL;
    qs = g_mq->ConnectionOpen(g_reg, msq_conn_cb, (void *)(intptr_t)cid, &ch);
    if (qs) { msq_log("ConnectionOpen 失败 0x%x", (unsigned)qs); g_mq->ConfigurationClose(cfg); msq_conn_teardown(cid); return -1; }
    pthread_mutex_lock(&g_mu);
    g_conn[cid - 1].cfg = cfg;
    g_conn[cid - 1].h = ch;
    pthread_mutex_unlock(&g_mu);

    /* 会话恢复（msquic：QUIC_PARAM_CONN_RESUMPTION_TICKET，连接启动前设） */
    if (sess_hex && *sess_hex) {
        size_t sl = strlen(sess_hex);
        uint8_t *tb = (sl / 2 > 0 && sl <= 16384) ? (uint8_t *)malloc(sl / 2) : NULL;
        if (tb) {
            int dl = msq_unhex(sess_hex, sl, tb);
            if (dl > 0) {
                qs = g_mq->SetParam(ch, QUIC_PARAM_CONN_RESUMPTION_TICKET, (uint32_t)dl, tb);
                if (qs) msq_log("SetParam(RESUMPTION_TICKET) 失败 0x%x（降级为完整握手）", (unsigned)qs);
            }
            free(tb);
        }
    }

    qs = g_mq->ConnectionStart(ch, cfg, QUIC_ADDRESS_FAMILY_UNSPEC, ip, (uint16_t)port);
    if (!msq_qok(qs)) { msq_log("ConnectionStart 失败 0x%x（%s:%d）", (unsigned)qs, ip, port); msq_conn_teardown(cid); return -1; }

    int64_t deadline = msq_now_ms() + 10000;
    int ok = 0;
    pthread_mutex_lock(&g_mu);
    msq_conn *c = &g_conn[cid - 1];
    for (;;) {
        if (!c->used || c->closing) break;
        if (c->hs_done) { ok = 1; break; }
        if (c->peer_closed) break;
        int64_t remain = deadline - msq_now_ms();
        if (remain <= 0) break;
        msq_wait_locked((int)(remain > 100 ? 100 : remain));
    }
    pthread_mutex_unlock(&g_mu);
    if (!ok) {
        msq_log("连接握手失败/超时（%s:%d）", ip, port);
        msq_conn_teardown(cid);
        return -1;
    }

    /* 首条 bidi 流（sid 0）—— h3_client_send_request 用 first_stream 找它 */
    if (msq_stream_open_impl(cid, 0) < 0) { msq_conn_teardown(cid); return -1; }
    return cid;
}

int64_t px_quic_raw_connect(const char *ip, int port, const char *alpn) {
    return msq_connect_impl(ip, port, alpn, NULL);
}

int64_t px_quic_raw_open_stream(int64_t conn) {
    return msq_stream_open_impl(conn, 0);
}
int64_t px_quic_raw_open_uni_stream(int64_t conn) {
    return msq_stream_open_impl(conn, 1);
}

int64_t px_quic_raw_send_on(int64_t conn, int64_t sid, const uint8_t *data, int len, int fin) {
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(conn);
    msq_stream *s = c ? msq_stream_get_locked(c, sid) : NULL;
    HQUIC h = s ? s->h : NULL;
    int closing = c ? c->closing : 1;
    pthread_mutex_unlock(&g_mu);
    if (!s || !h || closing) return -1;
    if (len < 0) return -1;
    return msq_stream_send(s, h, data, (size_t)len, fin);
}

int64_t px_quic_raw_recv_on(int64_t conn, int64_t sid, uint8_t *out, int maxlen, int timeout_ms) {
    int64_t deadline = msq_now_ms() + (timeout_ms < 0 ? 0 : timeout_ms);
    msq_stream *s = NULL;
    int free_now = 0;
    size_t take = 0;

    pthread_mutex_lock(&g_mu);
    for (;;) {
        msq_conn *c = msq_conn_get_locked(conn);
        if (!c) { pthread_mutex_unlock(&g_mu); return 0; }
        s = msq_stream_get_locked(c, sid);
        if (!s) { pthread_mutex_unlock(&g_mu); return 0; }
        if (s->len > 0 || s->fin || s->shut || c->peer_closed) break;
        int64_t remain = deadline - msq_now_ms();
        if (remain <= 0) { pthread_mutex_unlock(&g_mu); return 0; }
        msq_wait_locked((int)(remain > 100 ? 100 : remain));
    }
    take = s->len;
    if (maxlen > 0 && take > (size_t)maxlen) take = (size_t)maxlen;
    if (take > 0) {
        if (out) memcpy(out, s->buf, take);
        if (take < s->len) { memmove(s->buf, s->buf + take, s->len - take); s->len -= take; }
        else s->len = 0;
    }
    if (s->shut && s->len == 0) free_now = 1;   /* 流已关且读空 ⇒ 回收槽 */
    pthread_mutex_unlock(&g_mu);
    if (free_now) msq_stream_free(s);
    return (int64_t)take;
}

int64_t px_quic_raw_poll(int64_t conn, int timeout_ms) {
    int64_t deadline = msq_now_ms() + (timeout_ms < 0 ? 0 : timeout_ms);
    pthread_mutex_lock(&g_mu);
    for (;;) {
        msq_conn *c = msq_conn_get_locked(conn);
        if (!c) { pthread_mutex_unlock(&g_mu); return -2; }
        msq_stream *best = NULL;
        for (int i = 0; i < MSQ_STREAMS; i++) {
            msq_stream *s = &c->st[i];
            if (s->used && !s->dying && s->len > 0 && (!best || s->sid < best->sid)) best = s;
        }
        if (best) { int64_t sid = best->sid; pthread_mutex_unlock(&g_mu); return sid; }
        if (c->peer_closed || c->closing) { pthread_mutex_unlock(&g_mu); return -1; }
        int64_t remain = deadline - msq_now_ms();
        if (remain <= 0) { pthread_mutex_unlock(&g_mu); return -1; }
        msq_wait_locked((int)(remain > 100 ? 100 : remain));
    }
}

int64_t px_quic_raw_first_stream(int64_t conn) {
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(conn);
    int64_t sid = c ? msq_default_stream_locked(c) : -1;
    pthread_mutex_unlock(&g_mu);
    return sid;
}

int px_quic_raw_stream_fin(int64_t conn, int64_t sid) {
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(conn);
    msq_stream *s = c ? msq_stream_get_locked(c, sid) : NULL;
    int fin = s ? s->fin : 0;
    pthread_mutex_unlock(&g_mu);
    return fin;
}

int64_t px_quic_raw_reset_stream(int64_t conn, int64_t sid, uint64_t app_err) {
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(conn);
    msq_stream *s = c ? msq_stream_get_locked(c, sid) : NULL;
    HQUIC h = s ? s->h : NULL;
    pthread_mutex_unlock(&g_mu);
    if (!h) return -1;
    QUIC_STATUS st = g_mq->StreamShutdown(h, QUIC_STREAM_SHUTDOWN_FLAG_ABORT, app_err);
    if (st) { msq_log("StreamShutdown(ABORT) 失败 0x%x（sid=%lld）", (unsigned)st, (long long)sid); return -1; }
    return 0;
}

/* 默认流（最小 sid）发送/接收（M46/M47 单流兼容语义） */
int64_t px_quic_raw_send(int64_t conn, const uint8_t *data, int len) {
    int64_t sid = px_quic_raw_first_stream(conn);
    if (sid < 0) return -1;
    return px_quic_raw_send_on(conn, sid, data, len, 0);
}

/* 阻塞接收至多 maxlen 字节（任一活跃流；消费式）。返回字节数 / 0 */
int64_t px_quic_raw_recv(int64_t conn, uint8_t *out, int maxlen, int timeout_ms) {
    int64_t sid = px_quic_raw_poll(conn, timeout_ms);
    if (sid < 0) return 0;
    return px_quic_raw_recv_on(conn, sid, out, maxlen, 0);
}

/* 关闭一条连接（语言层持有；托管连接不得由语言层关 —— 同 ngtcp2 守卫） */
bool px_quic_raw_close(int64_t conn) {
    if (conn < 1 || conn > MSQ_CONNS) return false;
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(conn);
    if (!c) { pthread_mutex_unlock(&g_mu); return false; }
    if (c->owner_listener > 0) {
        int lid = c->owner_listener;
        pthread_mutex_unlock(&g_mu);
        fprintf(stderr, "[quic-msquic] quic_close: 连接 %lld 由 listener %d 托管（连接线程拥有），"
                        "语言层不得关闭；请用 quic_close_listener\n", (long long)conn, lid);
        return false;
    }
    pthread_mutex_unlock(&g_mu);
    msq_conn_teardown(conn);
    return true;
}

bool px_quic_raw_close_listener(int64_t lid) {
    pthread_mutex_lock(&g_mu);
    msq_listener *ql = msq_lis_get_locked(lid);
    if (!ql) { pthread_mutex_unlock(&g_mu); return false; }
    ql->stopped = 1;
    for (int i = 0; i < MSQ_CONNS; i++) {
        if (g_conn[i].used && g_conn[i].owner_listener == (int)lid) {
            g_conn[i].closing = 1;
            g_conn[i].peer_closed = 1;
        }
    }
    pthread_cond_broadcast(&g_cv);
    HQUIC lh = ql->h, cfg = ql->cfg;
    ql->h = NULL; ql->cfg = NULL;
    pthread_mutex_unlock(&g_mu);

    if (lh) { g_mq->ListenerStop(lh); g_mq->ListenerClose(lh); }
    if (cfg) g_mq->ConfigurationClose(cfg);

    /* 等托管连接线程退出（至多 5s）—— h3 循环见 peer_closed → 退出 → 线程自己 teardown */
    int64_t deadline = msq_now_ms() + 5000;
    pthread_mutex_lock(&g_mu);
    for (;;) {
        int live = 0;
        for (int i = 0; i < MSQ_CONNS; i++)
            if (g_conn[i].used && g_conn[i].owner_listener == (int)lid) live++;
        if (live == 0) break;
        int64_t remain = deadline - msq_now_ms();
        if (remain <= 0) {
            msq_log("close_listener: 仍有 %d 条托管连接线程未退出（等 5s 超时）", live);
            break;
        }
        msq_wait_locked((int)(remain > 100 ? 100 : remain));
    }
    ql = msq_lis_get_locked(lid);
    if (ql) memset(ql, 0, sizeof(*ql));
    pthread_mutex_unlock(&g_mu);
    return true;
}

/* 对端地址（\"ip:port\"；无效 → 空串） */
void px_quic_raw_peer_addr(int64_t conn, char *out, size_t n) {
    if (!out || n == 0) return;
    out[0] = 0;
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(conn);
    if (c && c->peer[0]) snprintf(out, n, "%s", c->peer);
    pthread_mutex_unlock(&g_mu);
}

int64_t px_quic_raw_conn_epoch(int64_t conn) {
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(conn);
    int64_t e = c ? c->epoch : 0;
    pthread_mutex_unlock(&g_mu);
    return e;
}

void px_quic_set_conn_recycle_cb(px_quic_conn_recycle_cb cb) {
    g_recycle_cb = cb;
}

void px_quic_raw_h3_set_conn_cb(void (*cb)(int64_t conn, void *ud), void *ud) {
    g_conn_cb = cb;
    g_conn_ud = ud;
}

int64_t px_quic_raw_h3_listen(int port, const char *cert, const char *key) {
    return msq_listener_open(port, cert, key, 1, g_conn_cb, g_conn_ud);
}

int64_t px_quic_raw_h3_listen_cb(int port, const char *cert, const char *key,
                                 px_quic_conn_cb cb, void *ud) {
    return msq_listener_open(port, cert, key, 1, cb, ud);
}

/* ===================== 27 个 quic_* 语言内置（对齐 ngtcp2 后端签名/返回形状） ===================== */
static LXValue bi_quic_listen(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_listen 需要 (port: int)");
    return px_int(px_quic_raw_listen((int)args[0].as.i));
}

static LXValue bi_quic_accept(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 2 || args[0].type != PX_INT || args[1].type != PX_INT)
        px_error("R1002: quic_accept 需要 (listener: int, timeout_ms: int)");
    return px_int(px_quic_raw_accept(args[0].as.i, (int)args[1].as.i));
}

static LXValue bi_quic_connect(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 3 && nargs != 4)
        px_error("R1002: quic_connect 需要 (ip: str, port: int, alpn: str[, session: str]) 参数");
    if (nargs >= 4 && args[3].type != PX_STR && args[3].type != PX_NULL)
        px_error("R1002: quic_connect 的 session 需要字符串，实际是 %s", px_type_name(args[3]));
    if (args[0].type != PX_STR || args[1].type != PX_INT || args[2].type != PX_STR)
        px_error("R1002: quic_connect 需要 (ip: str, port: int, alpn: str[, session: str]) 参数");
    const char *sess = (nargs >= 4 && args[3].type == PX_STR) ? args[3].as.obj->as.str.data : NULL;
    return px_int(msq_connect_impl(args[0].as.obj->as.str.data, (int)args[1].as.i,
                                   args[2].as.obj->as.str.data, sess));
}

static LXValue bi_quic_connect_resume(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 4 || args[0].type != PX_STR || args[1].type != PX_INT ||
        args[2].type != PX_STR || args[3].type != PX_STR)
        px_error("R1002: quic_connect_resume 需要 (ip: str, port: int, alpn: str, session: str)");
    return px_int(msq_connect_impl(args[0].as.obj->as.str.data, (int)args[1].as.i,
                                   args[2].as.obj->as.str.data, args[3].as.obj->as.str.data));
}

static LXValue bi_quic_open_stream(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_open_stream 需要 (conn: int)");
    return px_int(px_quic_raw_open_stream(args[0].as.i));
}

static LXValue bi_quic_open_uni_stream(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_open_uni_stream 需要 (conn: int)");
    return px_int(px_quic_raw_open_uni_stream(args[0].as.i));
}

static LXValue bi_quic_send(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 2 || args[0].type != PX_INT) px_error("R1002: quic_send 需要 (conn: int, data: str)");
    if (args[1].type != PX_STR && args[1].type != PX_BYTES)
        px_error("R1002: quic_send 的 data 需要 str");
    const uint8_t *d = (const uint8_t *)args[1].as.obj->as.str.data;
    size_t n = (size_t)args[1].as.obj->as.str.len;
    int64_t sid = px_quic_raw_first_stream(args[0].as.i);
    if (sid < 0) return px_int(-1);
    return px_int(px_quic_raw_send_on(args[0].as.i, sid, d, (int)n, 0));
}

static LXValue bi_quic_send_stream(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 3 || args[0].type != PX_INT || args[1].type != PX_INT)
        px_error("R1002: quic_send_stream 需要 (conn: int, sid: int, data: str)");
    if (args[2].type != PX_STR && args[2].type != PX_BYTES)
        px_error("R1002: quic_send_stream 的 data 需要 str");
    const uint8_t *d = (const uint8_t *)args[2].as.obj->as.str.data;
    size_t n = (size_t)args[2].as.obj->as.str.len;
    return px_int(px_quic_raw_send_on(args[0].as.i, args[1].as.i, d, (int)n, 0));
}

static LXValue bi_quic_poll(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 2 || args[0].type != PX_INT || args[1].type != PX_INT)
        px_error("R1002: quic_poll 需要 (conn: int, timeout_ms: int)");
    return px_int(px_quic_raw_poll(args[0].as.i, (int)args[1].as.i));
}

static LXValue bi_quic_recv(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 2 || args[0].type != PX_INT || args[1].type != PX_INT)
        px_error("R1002: quic_recv 需要 (conn: int, maxlen: int)");
    int64_t sid = px_quic_raw_poll(args[0].as.i, 5000);
    if (sid < 0) return px_str("");
    int maxlen = (int)args[1].as.i;
    uint8_t tmp[4096];
    int cap = (maxlen > 0 && maxlen < (int)sizeof(tmp)) ? maxlen : (int)sizeof(tmp);
    int64_t got = px_quic_raw_recv_on(args[0].as.i, sid, tmp, cap, 0);
    if (got <= 0) return px_str("");
    return px_str_len((const char *)tmp, (int)got);
}

static LXValue bi_quic_recv_stream(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 4 || args[0].type != PX_INT || args[1].type != PX_INT ||
        args[2].type != PX_INT || args[3].type != PX_INT)
        px_error("R1002: quic_recv_stream 需要 (conn: int, sid: int, maxlen: int, timeout_ms: int)");
    int maxlen = (int)args[2].as.i;
    uint8_t tmp[4096];
    int cap = (maxlen > 0 && maxlen < (int)sizeof(tmp)) ? maxlen : (int)sizeof(tmp);
    int64_t got = px_quic_raw_recv_on(args[0].as.i, args[1].as.i, tmp, cap, (int)args[3].as.i);
    if (got <= 0) return px_str("");
    return px_str_len((const char *)tmp, (int)got);
}

static LXValue bi_quic_pool_stats(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 0) px_error("R1002: quic_pool_stats 不接受参数，实际给了 %d 个", nargs);
    int64_t lused = 0, cused = 0;
    pthread_mutex_lock(&g_mu);
    for (int i = 0; i < MSQ_LISTENERS; i++) if (g_lis[i].used) lused++;
    for (int i = 0; i < MSQ_CONNS; i++) if (g_conn[i].used) cused++;
    int64_t aok = g_alloc_ok, afail = g_alloc_fail, peak = g_live_peak;
    int64_t pclosed = g_peer_closed_cnt;
    pthread_mutex_unlock(&g_mu);
    const char *e = getenv("PX_H3_IDLE_MS");
    int idle = (!e || !*e) ? 8000 : atoi(e);
    if (idle < 50) idle = 50;
    if (idle > 60000) idle = 60000;
    LXValue d = px_dict();
    px_root_push_keep(d);
    px_dict_set(d, "listeners_max", px_int(MSQ_LISTENERS));
    px_dict_set(d, "listeners_used", px_int(lused));
    px_dict_set(d, "conns_max", px_int(MSQ_CONNS));
    px_dict_set(d, "conns_used", px_int(cused));
    px_dict_set(d, "conns_peak", px_int(peak));
    px_dict_set(d, "alloc_ok", px_int(aok));
    px_dict_set(d, "alloc_fail", px_int(afail));
    px_dict_set(d, "full_first_ms", px_int(afail ? 1 : 0));
    px_dict_set(d, "peer_closed_cnt", px_int(pclosed));
    px_dict_set(d, "cidtab_max", px_int(0));       /* msquic 内建 CID 路由，无自有表 */
    px_dict_set(d, "cidtab_used", px_int(0));
    px_dict_set(d, "cid_drop", px_int(0));
    px_dict_set(d, "path_migrated", px_int(0));
    px_dict_set(d, "path_missing", px_int(0));
    px_dict_set(d, "send_err", px_int(0));
    px_dict_set(d, "h3_idle_ms", px_int(idle));
    px_root_pop();
    return d;
}

static LXValue bi_quic_close(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_close 需要 (conn: int)");
    return px_bool(px_quic_raw_close(args[0].as.i));
}

static LXValue bi_quic_close_listener(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_close_listener 需要 (listener: int)");
    return px_bool(px_quic_raw_close_listener(args[0].as.i));
}

static LXValue bi_quic_h3_listen(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 && nargs != 3)
        px_error("R1002: quic_h3_listen 需要 (port) 或 (port, cert, key) 参数");
    if (args[0].type != PX_INT)
        px_error("R1002: quic_h3_listen 的 port 需要整数，实际是 %s", px_type_name(args[0]));
    if (nargs >= 2 && args[1].type != PX_NULL && args[1].type != PX_STR)
        px_error("R1002: quic_h3_listen 的 cert 需要字符串，实际是 %s", px_type_name(args[1]));
    if (nargs >= 3 && args[2].type != PX_NULL && args[2].type != PX_STR)
        px_error("R1002: quic_h3_listen 的 key 需要字符串，实际是 %s", px_type_name(args[2]));
    const char *cert = "", *key = "";
    if (nargs >= 3 && args[1].type == PX_STR && args[2].type == PX_STR) {
        cert = args[1].as.obj->as.str.data;
        key = args[2].as.obj->as.str.data;
    }
    return px_int(px_quic_raw_h3_listen((int)args[0].as.i, cert, key));
}

/* 会话票据（hex）—— 等 NewSessionTicket 至多 3s */
static LXValue bi_quic_session_save(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_session_save 需要 (conn: int)");
    int64_t conn = args[0].as.i;
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(conn);
    if (!c) { pthread_mutex_unlock(&g_mu); return px_str(""); }
    int64_t deadline = msq_now_ms() + 3000;
    while (!c->ticket_seen && !c->peer_closed && c->used) {
        int64_t remain = deadline - msq_now_ms();
        if (remain <= 0) break;
        msq_wait_locked((int)(remain > 100 ? 100 : remain));
    }
    uint8_t *t = NULL; size_t tl = 0;
    if (c->ticket && c->ticket_len > 0) {
        tl = c->ticket_len;
        t = (uint8_t *)malloc(tl);
        if (t) memcpy(t, c->ticket, tl);
    }
    pthread_mutex_unlock(&g_mu);
    if (!t) return px_str("");
    char *hex = (char *)malloc(tl * 2 + 1);
    if (!hex) { free(t); return px_str(""); }
    static const char H[] = "0123456789abcdef";
    for (size_t i = 0; i < tl; i++) { hex[i * 2] = H[t[i] >> 4]; hex[i * 2 + 1] = H[t[i] & 15]; }
    hex[tl * 2] = 0;
    LXValue r = px_str(hex);
    free(hex); free(t);
    return r;
}

static LXValue bi_quic_conn_resumed(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_conn_resumed 需要 (conn: int)");
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(args[0].as.i);
    int r = c ? c->resumed : 0;
    pthread_mutex_unlock(&g_mu);
    return px_bool(r != 0);
}

/* 0-RTT：msquic 后端未实现（M531 之后）—— 诚实降级：save 返回 ""、connect_0rtt 退化为 1-RTT resume */
static LXValue bi_quic_0rtt_save(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_0rtt_save 需要 (conn: int)");
    return px_str("");
}

static LXValue bi_quic_connect_0rtt(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 4 || args[0].type != PX_STR || args[1].type != PX_INT ||
        args[2].type != PX_STR || args[3].type != PX_STR)
        px_error("R1002: quic_connect_0rtt 需要 (ip: str, port: int, alpn: str, session0rtt: str) 参数");
    fprintf(stderr, "[quic-msquic] quic_connect_0rtt：msquic 后端未实现 0-RTT（降级 1-RTT resume）\n");
    return px_int(msq_connect_impl(args[0].as.obj->as.str.data, (int)args[1].as.i,
                                   args[2].as.obj->as.str.data, args[3].as.obj->as.str.data));
}

static LXValue bi_quic_0rtt_rejected(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_0rtt_rejected 需要 (conn: int)");
    return px_bool(false);
}

static LXValue bi_quic_conn_handshake_done(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_conn_handshake_done 需要 (conn: int)");
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(args[0].as.i);
    int hd = c ? c->hs_done : 0;
    pthread_mutex_unlock(&g_mu);
    return px_bool(hd != 0);
}

static LXValue bi_quic_migrate(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 3 || args[0].type != PX_INT || args[1].type != PX_STR || args[2].type != PX_INT)
        px_error("R1002: quic_migrate 需要 (conn: int, local_ip: str, local_port: int)");
    fprintf(stderr, "[quic-msquic] quic_migrate：msquic 后端无「指定本地地址拨出」API（返回 false）\n");
    return px_bool(false);
}

static LXValue bi_quic_conn_path(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_conn_path 需要 (conn: int)");
    char buf[128] = "";
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(args[0].as.i);
    HQUIC h = c ? c->h : NULL;
    pthread_mutex_unlock(&g_mu);
    if (h) {
        QUIC_ADDR a; uint32_t al = sizeof(a);
        if (g_mq->GetParam(h, QUIC_PARAM_CONN_REMOTE_ADDRESS, &al, &a) == 0) msq_addr_str(&a, buf, sizeof(buf));
    }
    return px_str(buf);
}

static LXValue bi_quic_conn_local(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_conn_local 需要 (conn: int)");
    char buf[128] = "";
    pthread_mutex_lock(&g_mu);
    msq_conn *c = msq_conn_get_locked(args[0].as.i);
    HQUIC h = c ? c->h : NULL;
    pthread_mutex_unlock(&g_mu);
    if (h) {
        QUIC_ADDR a; uint32_t al = sizeof(a);
        if (g_mq->GetParam(h, QUIC_PARAM_CONN_LOCAL_ADDRESS, &al, &a) == 0) msq_addr_str(&a, buf, sizeof(buf));
    }
    return px_str(buf);
}

static LXValue bi_quic_set_max_client_streams(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 2 || args[0].type != PX_INT || args[1].type != PX_INT)
        px_error("R1002: quic_set_max_client_streams 需要 (listener: int, n_bidi: int)");
    pthread_mutex_lock(&g_mu);
    msq_listener *ql = msq_lis_get_locked(args[0].as.i);
    int ok = 0;
    if (ql) {
        int n = (int)args[1].as.i;
        if (n > 0 && n <= 65535) { ql->max_client_bidi = n; ok = 1; }
    }
    pthread_mutex_unlock(&g_mu);
    return px_bool(ok != 0);
}

static LXValue bi_quic_extend_max_streams(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 2 || args[0].type != PX_INT || args[1].type != PX_INT)
        px_error("R1002: quic_extend_max_streams 需要 (listener: int, add_bidi: int)");
    fprintf(stderr, "[quic-msquic] quic_extend_max_streams：msquic 后端未实现（返回 false）\n");
    return px_bool(false);
}

static LXValue bi_quic_streams_left(LXValue *args, int nargs, void *ctx) {
    (void)ctx;
    if (nargs != 1 || args[0].type != PX_INT) px_error("R1002: quic_streams_left 需要 (conn: int)");
    return px_int(-1);
}

/* ===================== 注册（runtime.c 的 px_register_builtins 调） ===================== */
void px_register_quic(void) {
    px_set_global("quic_listen", px_native("quic_listen", bi_quic_listen));
    px_set_global("quic_accept", px_native("quic_accept", bi_quic_accept));
    px_set_global("quic_connect", px_native("quic_connect", bi_quic_connect));
    px_set_global("quic_open_stream", px_native("quic_open_stream", bi_quic_open_stream));
    px_set_global("quic_open_uni_stream", px_native("quic_open_uni_stream", bi_quic_open_uni_stream));
    px_set_global("quic_send", px_native("quic_send", bi_quic_send));
    px_set_global("quic_send_stream", px_native("quic_send_stream", bi_quic_send_stream));
    px_set_global("quic_recv", px_native("quic_recv", bi_quic_recv));
    px_set_global("quic_recv_stream", px_native("quic_recv_stream", bi_quic_recv_stream));
    px_set_global("quic_poll", px_native("quic_poll", bi_quic_poll));
    px_set_global("quic_pool_stats", px_native("quic_pool_stats", bi_quic_pool_stats));
    px_set_global("quic_close", px_native("quic_close", bi_quic_close));
    px_set_global("quic_close_listener", px_native("quic_close_listener", bi_quic_close_listener));
    px_set_global("quic_h3_listen", px_native("quic_h3_listen", bi_quic_h3_listen));
    px_set_global("quic_connect_resume", px_native("quic_connect_resume", bi_quic_connect_resume));
    px_set_global("quic_session_save", px_native("quic_session_save", bi_quic_session_save));
    px_set_global("quic_conn_resumed", px_native("quic_conn_resumed", bi_quic_conn_resumed));
    px_set_global("quic_0rtt_save", px_native("quic_0rtt_save", bi_quic_0rtt_save));
    px_set_global("quic_connect_0rtt", px_native("quic_connect_0rtt", bi_quic_connect_0rtt));
    px_set_global("quic_0rtt_rejected", px_native("quic_0rtt_rejected", bi_quic_0rtt_rejected));
    px_set_global("quic_conn_handshake_done", px_native("quic_conn_handshake_done", bi_quic_conn_handshake_done));
    px_set_global("quic_migrate", px_native("quic_migrate", bi_quic_migrate));
    px_set_global("quic_conn_path", px_native("quic_conn_path", bi_quic_conn_path));
    px_set_global("quic_conn_local", px_native("quic_conn_local", bi_quic_conn_local));
    px_set_global("quic_set_max_client_streams", px_native("quic_set_max_client_streams", bi_quic_set_max_client_streams));
    px_set_global("quic_extend_max_streams", px_native("quic_extend_max_streams", bi_quic_extend_max_streams));
    px_set_global("quic_streams_left", px_native("quic_streams_left", bi_quic_streams_left));
    px_ffi_register("quic_listen", bi_quic_listen);
    px_ffi_register("quic_accept", bi_quic_accept);
    px_ffi_register("quic_connect", bi_quic_connect);
    px_ffi_register("quic_open_stream", bi_quic_open_stream);
    px_ffi_register("quic_open_uni_stream", bi_quic_open_uni_stream);
    px_ffi_register("quic_send", bi_quic_send);
    px_ffi_register("quic_send_stream", bi_quic_send_stream);
    px_ffi_register("quic_recv", bi_quic_recv);
    px_ffi_register("quic_recv_stream", bi_quic_recv_stream);
    px_ffi_register("quic_poll", bi_quic_poll);
    px_ffi_register("quic_pool_stats", bi_quic_pool_stats);
    px_ffi_register("quic_close", bi_quic_close);
    px_ffi_register("quic_close_listener", bi_quic_close_listener);
    px_ffi_register("quic_h3_listen", bi_quic_h3_listen);
    px_ffi_register("quic_connect_resume", bi_quic_connect_resume);
    px_ffi_register("quic_session_save", bi_quic_session_save);
    px_ffi_register("quic_conn_resumed", bi_quic_conn_resumed);
    px_ffi_register("quic_0rtt_save", bi_quic_0rtt_save);
    px_ffi_register("quic_connect_0rtt", bi_quic_connect_0rtt);
    px_ffi_register("quic_0rtt_rejected", bi_quic_0rtt_rejected);
    px_ffi_register("quic_conn_handshake_done", bi_quic_conn_handshake_done);
    px_ffi_register("quic_migrate", bi_quic_migrate);
    px_ffi_register("quic_conn_path", bi_quic_conn_path);
    px_ffi_register("quic_conn_local", bi_quic_conn_local);
    px_ffi_register("quic_set_max_client_streams", bi_quic_set_max_client_streams);
    px_ffi_register("quic_extend_max_streams", bi_quic_extend_max_streams);
    px_ffi_register("quic_streams_left", bi_quic_streams_left);
}
