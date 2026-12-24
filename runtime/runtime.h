// 普贤 (PuXian) C 运行时库 — runtime.h
// M4 编译模式：动态值系统 + 内置函数
// MVP 策略：值对象不自动释放（进程退出回收），后续 M6 加 GC
#ifndef PX_RUNTIME_H
#define PX_RUNTIME_H

// ══════════════════════════════════════════════════════════════════════════════
// M507（第 3 期 · 资源上限）：**外部可控长度 → 分配量**的统一预算（跨 TU 共享）
//   验收口径：所有外部可控长度在「分配前」有预算；超限按既有错误通道**响亮**拒绝
//   （R1006 / null / Err），绝不「先分配再检查」，绝不静默截断。
//   集中一处的原因：修前同一道理散成 16 个各自为政的魔法数（4096 / 65535 / atoi…），
//   六轮立项（M479/M483/M485/M493/M494/M495/M496）各发现同族 —— 改一处漏一处。
// ══════════════════════════════════════════════════════════════════════════════
#define PX_BUDGET_CAPTURE  (64LL * 1024 * 1024)    // 子进程捕获输出（os_capture / os_spawn_capture / px_exec）
#define PX_BUDGET_FILE     (256LL * 1024 * 1024)   // read_file / read_at 单次读取
#define PX_BUDGET_GZIP     (256LL * 1024 * 1024)   // 解压输出（防 zip bomb）
#define PX_BUDGET_HTTP     (64LL * 1024 * 1024)    // HTTP 客户端响应体（CL / chunked 总量）
#define PX_BUDGET_SSE      (8LL * 1024 * 1024)     // SSE 单行 / 单事件（client pending 与 rbuf）
#define PX_BUDGET_WS       (64LL * 1024 * 1024)    // WebSocket 单条消息（分片累积）
#define PX_BUDGET_JSON_IDX (1000000LL)             // json_path_set 可物化元素数（R1006 的 range 4M 同族）
#define PX_BUDGET_INPUT    (8LL * 1024 * 1024)     // input() 单行
#define PX_BUDGET_ENV      (96 * 1024)             // PX_INIT_GLOBALS（环境变量注入；内核单串上限 128KB）

#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdlib.h>
#include <pthread.h>
#include <signal.h>      // M93-S2: sigset_t（协程 worker GC 信号屏蔽导出 API 参数）
#include <setjmp.h>      // M392（PX-025）：PxTryFrame 内嵌 jmp_buf（try/catch 帧栈，跨 TU 声明）
#include <sys/types.h>   // ssize_t（PxConn 读写返回）
#include <poll.h>        // M256：px_io_poll 的 struct pollfd（IO 原语声明，跨 TU）
#include <sys/epoll.h>   // M256：px_io_epoll_wait 的 struct epoll_event
#include <sys/socket.h>  // M256：px_io_recvfrom/accept/connect 的 struct sockaddr（**必须**在此声明，
                         //        否则参数表里的 struct sockaddr 会成为「原型作用域」的新类型 ⇒ 与
                         //        runtime.c 的定义冲突：conflicting types for 'px_io_recvfrom'）

// ---- Windows 平台垫片（2026-11-30，P0）----------------------------------
// 设计：**全仓唯一**的平台条件编译入口。核心逻辑（runtime.c / vm.c / coro.c）
//   里不出现 #ifdef _WIN32，Windows 与 Linux 走同一份源码、同一套判据。
//   -I<repo>/runtime/win32/shim 让 <poll.h>/<sys/epoll.h>/<ucontext.h> 等在
//   mingw（无这些 POSIX 头）下解析到垫片；具体能力真/桩见 pxcompat.h。
#ifdef _WIN32
#include "pxcompat.h"
#endif
#ifdef __APPLE__
#include "darwin/shim/darwin_port.h"   /* M535：st_mtim → st_mtimespec 等名字/常量对齐 */
#endif

// 文件修改时间（纳秒）：Linux 用 struct stat 的 st_mtim；Windows 无该字段，
// 只能退到秒级 st_mtime（精度损失已在 PORTING_WINDOWS.md §5 第 1 条登记）。
#ifndef PX_STAT_MTIME_NS
#ifdef _WIN32
#define PX_STAT_MTIME_NS(st) ((int64_t)(st).st_mtime * 1000000000LL)
#else
#define PX_STAT_MTIME_NS(st) ((int64_t)(st).st_mtim.tv_sec * 1000000000LL + (int64_t)(st).st_mtim.tv_nsec)
#endif
#endif

// 本机时区偏移（秒）：Linux 直接读 tm_gmtoff；Windows 用 GetTimeZoneInformation
// 计算，注意 Bias 的符号与「UTC = local + bias」相反（§5 第 2 条）。
#ifndef PX_TM_GMTOFF
#ifdef _WIN32
// 注意：函数签名里**不能出现 struct tm** —— runtime.h 早于 <time.h> 被包含，
//   原型作用域里的 struct tm 会成为与真 struct tm 不同的类型（同下方 sockaddr 的坑）。
//   故这里走「无参」入口，由实现自己 localtime + GetTimeZoneInformation。
#define PX_TM_GMTOFF(tm) ((void)(tm), px_win_local_gmtoff())
#ifdef __cplusplus
extern "C" {
#endif
int64_t px_win_local_gmtoff(void);
#ifdef __cplusplus
}
#endif
#else
#define PX_TM_GMTOFF(tm) ((int64_t)(tm)->tm_gmtoff)
#endif
#endif

// read/write 的 fd 语义：POSIX 上**同一组调用**同时支持套接字与文件
// （`unix_connect()` 返回的 fd 就是靠 read/write 收发的）。Windows 的 CRT
// `_read/_write` 不认套接字句柄（对 socket fd 直接 EBADF）⇒ Windows 下改走
// 「按 fd 类型分派」的实现（套接字 → recv/send，文件 → _read/_write）。
// 实测症状（未修时）：AF_UNIX 上 write(fd,…) 恒 -1、http_unix 报「连接关闭」。
#ifndef PX_IO_READ
#ifdef _WIN32
#define PX_IO_READ(fd, buf, n)  px_win_read((fd), (buf), (n))
#define PX_IO_WRITE(fd, buf, n) px_win_write((fd), (buf), (n))
#else
#define PX_IO_READ(fd, buf, n)  read((fd), (buf), (n))
#define PX_IO_WRITE(fd, buf, n) write((fd), (buf), (n))
#endif
#endif

#ifdef __cplusplus
extern "C" {
#endif

// ==================== 值类型 ====================
typedef enum {
    PX_NULL = 0,
    PX_BOOL,
    PX_INT,
    PX_FLOAT,
    PX_STR,
    PX_BYTES,   // M23b：二进制安全字节串（带长度，可含 NUL；union 复用 str 的 data/len）
    PX_LIST,
    PX_DICT,
    PX_FUNC,    // 用户函数（编译为 C 函数）
    PX_NATIVE,  // 内置函数
    PX_STRUCT,  // 结构体实例
    PX_ENUM,    // 枚举值
    PX_TUPLE,   // 元组
    PX_CHAN,    // 通道（并发原语）
    PX_MUTEX,   // 互斥锁（M13：P1 锁原语）
    PX_RWLOCK,  // 读写锁（M13：读多写少）
    PX_GEN,     // 生成器（M32：生成器表达式延迟物化）
    PX_RESULT,  // Result 值（M39：Ok(T) | Err(E)，spec §3.5 错误处理唯一通道）
    // M181（第 59 轮 · 缺陷 193）：**未初始化哨兵** —— 帧内绑定槽的初值。
    //   语义（三轨一条真相，参考 = 解释轨）：**读到哨兵 ⇒ R1001 未定义变量: 'x'**
    //   —— 与「已声明且值为 null」严格区分（修前两者不可分 ⇒ 静默给 null）。
    //   只在 runtime 出现；解释轨是动态 env，天然无此问题，无需哨兵。
    PX_UNINIT,
    PX_TYPE_MAX // ← M135（缺陷 86 根治）哨兵：仅用于「类型表尺寸」编译期断言，不是真实类型
} LXType;

typedef struct LXValue LXValue;
typedef struct LXObject LXObject;
struct PxCoro;   // M93-S3：帧协程（coro.c）——对象协程等待者链表节点类型前向声明

// 用户函数签名：args 数组 + 参数个数 + 上下文
typedef LXValue (*LXFuncPtr)(LXValue* args, int nargs, void* ctx);

struct LXValue {
    LXType type;
    union {
        bool b;
        int64_t i;
        double f;
        LXObject* obj;
    } as;
};

struct LXObject {
    LXType type;
    unsigned gc_mark : 1;   // M8 GC：标记-清除标记位
    unsigned is_mmap : 1;   // M57-S2：PX_BYTES 的 data 指向 mmap 映射区（GC 回收走 munmap 而非 xfree）
    union {
        struct {
            char* data; int len;
            // M106-S2（Issue 33-A）：str 惰性 rune 缓存 —— 把 s[i] / len(s) / for ch in s
            //   从 O(n) 降为摊还 O(1)。仅 PX_STR 使用；PX_BYTES 共享同一表示，但恒为
            //   (-1, 0, NULL)，且按 type 分派，绝不为 bytes 建表。
            //     rune_len ：px_unicode_len_n 的缓存值（-1 = 未计算）
            //     offs_cnt ：rune_offs 表有效条目数（表已分配 offs_cnt 个 int）
            //     rune_offs：惰性 rune→byte 起始偏移表（PX_STR_OFFS_MIN ≤ 字节长度 ≤ PX_STR_OFFS_MAX 时建；
            //               超上界回落线性走查，防巨串 4× 内存放大 —— M106-S3 护栏）
            //   二者均为纯数据（非 LXObject*）→ gc_mark_obj 的 PX_STR/PX_BYTES
            //   default 分支不扫描 union，precise/conservative 双模式都不受影响。
            int rune_len; int offs_cnt; int* rune_offs;
        } str;
        struct { LXValue* items; int len, cap; } list;
        // M396（PX-015）：idx = 桶索引快照链头（PXDictIdxSnap* · 惰性 · NULL = 无索引）。
        //   **不是 LXObject\***（桶里只存 int32 下标）⇒ GC 不扫它，但 px_obj_free 必须释放它。
        //   加这一个指针后本成员 32 字节，仍小于 union 内最大成员（func 40 字节）
        //   ⇒ sizeof(LXObject) **不变**（门 m396_dict_index 有尺寸判据盯着）。
        struct { char** keys; LXValue* vals; int len, cap; void* idx; } dict;
        // M129（qg-issue 87 缺陷 21）：闭包捕获环境（upvalue cell 字典）。
        //   `env` 为 px_null() = 无捕获（旧行为零变化）。有捕获时 **ctx 指向本字段**
        //   （`&o->as.func.env`）—— 必须存在对象内：GC 只扫已知对象字段，
        //   把环境挂成堆上裸指针会漏标（环境被回收 ⇒ 闭包读悬垂）。
        struct { char* name; LXFuncPtr fn; void* ctx; LXValue env; } func;
        struct { char* name; LXFuncPtr fn; } native;
        struct { char* type_name; char** fnames; LXValue* fvals; int nfields; } struct_inst;
        // M372（data enum 载荷）：payload = 载荷 dict（键 "0"…"N-1"）或 px_null()
        //   —— 与解释轨 it_enum(t,v,payload) 同构。键用**位置序号**而不是字段名：
        //   旧位置写法 `V(float)` 没有字段名，两条写法共用同一表示（三轨不必各带一张字段名表）。
        struct { char* type_name; char* variant; LXValue payload; } enum_inst;
        struct { LXValue* items; int len; } tuple;
        struct {
            int cap;          // 缓冲容量（0 = 无缓冲 rendezvous）
            int len;          // 当前缓冲元素数
            int head;         // 环形缓冲头
            int closed;       // 是否已关闭
            LXValue* buf;     // 缓冲数组（cap 个）
            pthread_mutex_t mu;
            pthread_cond_t cv_send;  // 发送者等待（缓冲满 / 无缓冲等接收者）
            pthread_cond_t cv_recv;  // 接收者等待（缓冲空）
            int recv_waiting;        // 无缓冲：等待中的接收者数
            // M93-S3：协程等待者链表（帧协程让出登记；与 pthread cond_wait 双轨共存，
            //   唤醒方在 mu 保护下摘链入就绪队列）。协程节点 next 指针 = PxCoro.w_next。
            struct PxCoro* cw_send;  // 协程 send 等待者（满 / 无缓冲等接收者）
            struct PxCoro* cw_recv;  // 协程 recv 等待者（空）
        } chan;
        struct {
            pthread_mutex_t mu;      // 保护 locked
            pthread_cond_t cv;       // 等待者
            int locked;              // 是否被持有
            struct PxCoro* cw;       // M93-S3：协程 lock 等待者（互斥锁持有者让出）
        } mutex;
        struct {
            pthread_mutex_t mu;      // 保护状态
            pthread_cond_t cv;
            int readers;             // 活跃读者数
            int writer;              // 写者持有
            int writer_waiting;      // 等待中的写者数（写优先）
            // M93-S3：协程等待者链表（写优先：先唤醒 cw_w，无则 cw_r）
            struct PxCoro* cw_w;
            struct PxCoro* cw_r;
        } rwlock;
        struct {
            LXValue  list;           // 物化后的列表
            int      cursor;         // gen_next 游标
            // M34 惰性生成器：is_lazy=1 时从 seq 逐项取（不展开），filter 检查 + transform 求值
            int      is_lazy;
            LXValue  seq;            // 迭代源（list / range）
            LXValue  transform;      // 变换闭包 fn(x){expr}
            LXValue  filter;         // 过滤闭包 fn(x){cond}（PX_NULL = 全通过）
        } gen;
        struct {
            int      ok;             // M39：1 = Ok(T)，0 = Err(E)
            LXValue  value;          // 载荷（Ok 的 T 或 Err 的 E）
        } result;
    } as;
};

// ==================== 值构造 ====================

LXValue px_null(void);
// M181（第 59 轮 · 缺陷 193）：**未初始化哨兵** 的构造与检查。
//   发射器纪律：帧内 hoist 局部槽初值 = px_uninit()（参数槽不用 —— 参数永远已初始化）；
//   在「编译器无法证明声明必已执行」的读点发 px_chk_uninit(值, "名")。
//   真值已初始化 ⇒ 检查必过（语义无害，只是多一条指令）。
LXValue px_uninit(void);
//   **返回值 = 入参 v** —— 发射器要能把它包在任意表达式位置（`f(px_chk_uninit(_v1,"x"))`），
//   而不是只能当独立语句。C 的函数实参求值顺序未定义，但本检查无副作用（只可能报错），
//   顺序无关正确性。
LXValue px_chk_uninit(LXValue v, const char* name);
LXValue px_bool(bool b);
LXValue px_int(int64_t i);
LXValue px_float(double f);
LXValue px_str(const char* s);
LXValue px_str_len(const char* s, int len);
// M155（第 37 轮 · 缺陷 148）：含内嵌 NUL 的**常量** —— 长度由 C 的 `sizeof(lit) - 1` 在
//   **编译期**给出（发射器无需「字节长」函数；八进制 `\000` 转义与值字节一一对应）。
//   红线：只能用于**字符串字面量**（sizeof 对指针/表达式语义不同）。
#define PX_STR_LIT(lit) px_str_len(lit, (int)sizeof(lit) - 1)
// M153（第 35 轮）：常量池 —— **仅限地址恒定的静态字面量**（不得传栈/堆缓冲）
LXValue px_str_const(const char* s);
LXValue px_str_const_n(const char* s, int len);   // M155：显式字节长（含内嵌 NUL 的常量）
// M23b：二进制安全字节串构造（复制 len 字节，可含 NUL）
LXValue px_bytes_len(const void* data, int len);
LXValue px_list(int cap);
LXValue px_list_n(LXValue* items, int n);
LXValue px_dict(void);
LXValue px_func(const char* name, LXFuncPtr fn, void* ctx);
// M129（qg-issue 87 缺陷 21）：带捕获环境的函数对象（闭包）。ctx 自动指向 env 字段。
LXValue px_func_env(const char* name, LXFuncPtr fn, LXValue env);
// M129：upvalue cell（单元素盒子，引用语义）。以 list 承载 ⇒ GC 自动可达。
LXValue px_cell(LXValue v);
LXValue px_cell_get(LXValue cell);
void    px_cell_set(LXValue cell, LXValue v);
// M129：闭包体内取捕获 cell（ctx = &env）；取不到返回 px_null()。
LXValue px_env_lookup(void* ctx, const char* name);
LXValue px_native(const char* name, LXFuncPtr fn);

// M42：FFI 注册表（runtime_ffi.c）—— 显式 C 库 import 的 C 桥
void    px_ffi_register(const char* name, LXFuncPtr fn);
// M200（缺陷 240）：把 FFI 表发布成全局 native（编译轨的 extern def 名走 GETG，必须有全局）
void    px_ffi_publish_globals(void);
bool    px_ffi_has(const char* name);
bool    px_global_native(const char* name, LXValue* out);   // M68：非致命全局 native 查询（ffi_call 双表兜底）
LXValue bi_ffi_call(LXValue* args, int nargs, void* ctx);   // ffi_call(name, args_list)
// M158（第 40 轮 · 缺陷 114）：解释轨函数值桥（runtime_ffi.c）——
//   解释轨把用户函数包装成 dict（{"__ufn__":…}/{"__builtin__":…}），而 runtime native
//   按 PX_FUNC/PX_NATIVE 校验函数参数 ⇒ 直接把包装 dict 转发会 px_error（不可捕获）。
//   interp_bridge_install(cb)：解释器启动时注册它自己的调度函数（全局表，GC 根）；
//   interp_bridge(v)：显式造桥（包装 dict → PX_FUNC 桥；已是真函数值原样返回）。
//   bi_ffi_call 内部对参数列表**自动桥接** ⇒ 解释轨零 extern def 的裸脚本一处修复全族生效。
LXValue bi_interp_bridge(LXValue* args, int nargs, void* ctx);
LXValue bi_interp_bridge_install(LXValue* args, int nargs, void* ctx);
void    px_register_quic(void);                          // M46：QUIC 绑定（runtime_quic.c）
void    px_register_h3(void);                            // M47：HTTP/3 语义层（runtime_h3.c）
void    px_register_h3_qpack_dyn(void);                  // M49：QPACK 动态表 + SETTINGS（runtime_h3_qpack_dyn.c）
void    px_register_zlib(void);                          // M61-S1：zlib 外部库绑定（runtime_zlib.c）
// M156（第 38 轮）：零依赖 ONNX 解析面（runtime_onnx.c + onnx_proto.c）
//   语言侧：onnx_model_open / onnx_info / onnx_initializer / onnx_initializer_names /
//           onnx_model_close —— 解析 .onnx（protobuf wire 自解），**不 dlopen 外部库**
//           （对照 Go 侧 embedding_engine_onnx.go 的 onnxruntime .so + cgo）。
//   模块裁剪：--no-onnx → -DPX_NO_ONNX（native 缺 → R1001），源文件同时移出编译集。
void    px_onnx_register(void);
// M47：QUIC raw 接口（runtime_quic.c 导出，供 runtime_h3.c 复用底层收发）
int64_t px_quic_raw_listen(int port);
int64_t px_quic_raw_accept(int64_t listener, int timeout_ms);
int64_t px_quic_raw_connect(const char* ip, int port, const char* alpn);
int64_t px_quic_raw_send(int64_t conn, const uint8_t* data, int len);
int64_t px_quic_raw_recv(int64_t conn, uint8_t* out, int maxlen, int timeout_ms);
// M50：QUIC 多流 raw 接口（runtime_quic.c 导出，供 runtime_h3.c 多路复用）
int64_t px_quic_raw_open_stream(int64_t conn);   // 本地 open 新 bidi 流 → sid | -1
int64_t px_quic_raw_open_uni_stream(int64_t conn); // M51：本地 open 新 uni 流 → sid | -1
int64_t px_quic_raw_send_on(int64_t conn, int64_t sid, const uint8_t* data, int len, int fin);
int64_t px_quic_raw_recv_on(int64_t conn, int64_t sid, uint8_t* out, int maxlen, int timeout_ms);
int64_t px_quic_raw_reset_stream(int64_t conn, int64_t sid, uint64_t app_err);   // M529：RESET_STREAM（响亮失败）
int64_t px_quic_raw_poll(int64_t conn, int timeout_ms);      // 任一活跃流有数据 → sid | -1/-2
int64_t px_quic_raw_first_stream(int64_t conn);              // 最小活跃 sid（默认流）|-1
bool    px_quic_raw_close(int64_t conn);
bool    px_quic_raw_close_listener(int64_t listener);
// M53：HTTP/3 server 多连接托管（runtime_quic.c）——单 fd 收包路由 + 自动 accept
// M295（缺陷 508）·第三面：**「连接上限」曾经分散在三处、各自硬编码 64** ——
//   `runtime_quic.c` 的 QUIC_CONN_MAX（连接槽）、`runtime_h3.c` 的 H3_MAX_CONN（H3 会话表）、
//   `runtime_h3_qpack_dyn.c` 的 QD_MAX_SESS（QPACK 动态表会话）。只抬一道闸门没用：
//   实测把 QUIC_CONN_MAX 抬到 256 后，abrupt 档**仍然第 64 次 TIMEOUT**（短头包路由到了、
//   请求却无响应 ⇒ 客户端见 TIMEOUT 而非 connect-fail）。
//   ⇒ 收敛为**单一真相**：三处都引用本宏（M185「两处写同一规则 = 结构性分叉隐患」）。
//   内存代价：三个表都按此维度静态分配（BSS，不触碰不占页）—— 实测见 CHANGELOG 的量化。
#define PX_QUIC_CONN_MAX 256

typedef void (*px_quic_conn_cb)(int64_t conn, void* ud);     // 每连接处理回调（握手后）
void    px_quic_raw_h3_set_conn_cb(px_quic_conn_cb cb, void* ud);
int64_t px_quic_raw_h3_listen(int port, const char* cert, const char* key); // → listener id | -1
// M53-S3：以显式连接回调启动 H3 listener（runtime_h3.c 管道托管用）；对端地址查询
int64_t px_quic_raw_h3_listen_cb(int port, const char* cert, const char* key,
                                 px_quic_conn_cb cb, void* ud);
void    px_quic_raw_peer_addr(int64_t conn, char* out, size_t n);   // 连接对端 "ip:port"
// M225（缺陷 327）：连接代次 + 回收钩子 —— HTTP/3 会话状态（QPACK 动态表 / 流缓冲 / 上次流 id）
//   按 **conn 号**（= QUIC 槽位号）索引，而槽位**可复用**；若不在连接回收时清掉，
//   新连接会继承上一个连接的 QPACK 上下文（QUIC 层正常、H3 层解不出 ⇒ 客户端超时）。
int64_t px_quic_raw_conn_epoch(int64_t conn);            // 连接代次（槽位复用后不同）| 0=无此连接
typedef void (*px_quic_conn_recycle_cb)(int64_t conn);
void    px_quic_set_conn_recycle_cb(px_quic_conn_recycle_cb cb);
void    px_h3_recycle_conn(int64_t conn);                // runtime_h3.c：清该 conn 的 h3 会话状态
// M53-S4：指定流对端 FIN 是否已到（1=是/0=否或流不存在）—— H3 server 判请求无 body
int     px_quic_raw_stream_fin(int64_t conn, int64_t sid);
LXValue px_struct(const char* type_name, char** fnames, LXValue* fvals, int nfields);
LXValue px_enum(const char* type_name, const char* variant);
// M237：枚举构造统一入口（known=编译期判定的变体存在性）+ 实参个数错
LXValue px_enum_checked(const char* type_name, const char* variant, int known);
void px_enum_arity(const char* type_name, int got) __attribute__((noreturn));
// M89-S3-B3b：enum 值变体名（match 模式匹配 subject.type==PX_ENUM && variant==name 用；
//   非 enum → px_null，不报错——对齐 cg 的 type 短路判断）
LXValue px_enum_variant(LXValue v);
// M372（data enum 载荷）：带载荷构造 / 取载荷。
//   px_enum_payload：payload 传 px_null() ⇒ 退化为无载荷变体（与 px_enum 同值）。
//   px_enum_payload_of：非 enum / 无载荷 ⇒ px_null()（不报错，对齐 px_enum_variant 口径）。
LXValue px_enum_payload(const char* type_name, const char* variant, LXValue payload);
LXValue px_enum_payload_of(LXValue v);
// M372：match 解构的**结构判据** —— subject 是 enum 且载荷恰好 n 项（n=0 ⇒ 只看变体）。
//   与 px_match_tuple 同族：多/少都**不匹配**（落到下一个 arm，不报错）。
bool px_match_enum_payload(LXValue v, int n);
// M372：`case Shape.Circle:`（不跟括号）的判据 —— 类型名 + 变体名同时相等（载荷不参与）。
//   tv 形如 "Shape.Circle"。为什么要类型名：同名变体在两个枚举里是**不同构造器**
//   （解释轨 i_match_pattern 的 PatLiteral 分支一直比 `__enum__`，编译轨修前只比变体名）。
bool px_enum_is(LXValue v, const char* tv);
LXValue px_tuple(LXValue* items, int len);
// M32：生成器对象（创建时物化，gen_next 逐项消费）
LXValue px_gen_from_list(LXValue list);
// M34：惰性生成器（单层 for 延迟求值：seq 不展开，transform/filter 闭包 gen_next 时调用）
LXValue px_gen_lazy(LXValue seq, LXValue transform, LXValue filter);
LXValue px_gen_next(LXValue g);
// S3-D 止血：外部 GC 根标记（vm.c 帧槽等堆上根区间 → 补进当前 GC 标记集）
void px_gc_mark_slots(LXValue* base, int n);
// VM 活跃帧槽根标记实现（vm.c；runtime 单线程 GC 弱引用调用）
void px_vm_gc_mark(void);
// M39：Result 构造 / 判断 / 解包（spec §3.5）
LXValue px_ok(LXValue v);
LXValue px_err(LXValue v);
LXValue px_some(LXValue v);
bool    px_is_result(LXValue v);
bool    px_result_ok(LXValue v);
LXValue px_result_unwrap(LXValue v);

// ==================== 类型判断 ====================

bool px_is_null(LXValue v);
bool px_is_truthy(LXValue v);
const char* px_type_name(LXValue v);

// ==================== 运算 ====================

LXValue px_add(LXValue a, LXValue b);
LXValue px_sub(LXValue a, LXValue b);
LXValue px_mul(LXValue a, LXValue b);
LXValue px_div(LXValue a, LXValue b);

// M215（第 94 轮 · 缺陷 305/306）：**整数整除/取模的唯一实现**。
//   历史教训：`px_idiv`（runtime.c）与 `pxc_vm` 的 `PXOP_IDIV`/`PXOP_MOD` 快路径
//   **各写了一遍同样的公式** ⇒ 两边**一致地错**，而任何「三轨对拍门」都看不见
//   （三轨跑的是同一份语义）。
//     ① 商不能由 `(n - r) / d` 求：`n` 接近 `INT64_MIN` 且 `r > 0` 时 `n - r` 溢出
//        （构建未开 `-fwrapv` ⇒ UB；实测回绕 ⇒ **商符号翻转**：`-(2^63-1) // 3`
//        曾静默给 `+3074457345618258602`，真值 `-3074457345618258603`）。
//        改为「**截断商 + ±1 调整**」（= Rust `div_euclid` 的写法），全程不做可溢出的减法。
//     ② 余数调整里 `-d` 在 `d == INT64_MIN` 上溢出；改写 `r -= d`（`r<0,d<0` ⇒
//        `r + |d| ∈ (0,|d|)`，**无溢出**）。
//     ③ `n == INT64_MIN && d == -1` 是唯一令硬件 `idiv` 触发陷阱（**SIGFPE + core**）
//       的组合，也是唯一**真值不可表示**的情形（真商 = `+2^63`）⇒ 按 **Go 规范**
//        回绕为 `INT64_MIN`（与「一元负号在 `INT64_MIN` 回绕」「`+`/`*`/`<<` 静默回绕」
//        同族，且不变量 `a == q*b + r` 在回绕算术下**成立**）。
//   调用方保证 `d != 0`。权威口径：docs/PUXIAN_CHEATSHEET.md 事实 239 · docs/spec.md §算术。
static inline int64_t px_idiv64(int64_t n, int64_t d) {
    if (n == INT64_MIN && d == -1) return INT64_MIN;
    int64_t q = n / d;
    if (n % d < 0) q += (d > 0 ? -1 : 1);
    return q;
}
static inline int64_t px_imod64(int64_t n, int64_t d) {
    if (n == INT64_MIN && d == -1) return 0;
    int64_t r = n % d;
    if (r < 0) { if (d > 0) r += d; else r -= d; }
    return r;
}

LXValue px_idiv(LXValue a, LXValue b);
LXValue px_mod(LXValue a, LXValue b);

// ═══ M216（第 95 轮 · 缺陷 308）：浮点→int 的**唯一**转换入口 ═══
//   `(int64_t)f` 在 `f` 越界/非有限时是 C11 6.3.1.4p1 的**未定义行为**：
//   x86_64 `cvttsd2si` 给 INT64_MIN（不定值哨兵）、aarch64 `fcvtzs` **饱和**给 INT64_MAX
//   ⇒ 同一份源码在**两个架构上打印不同的数**（都是静默的）。
//   口径：非有限或落在 [INT64_MIN, 2^63) 之外 ⇒ **R1003 响亮**（与 `px_str_to_i64`
//   「str→int 溢出即非法」同向）；`what` 是出错消息里的操作名。见 runtime.c 的实现注释。
int64_t px_f2i(double f, const char* what);
LXValue px_pow(LXValue a, LXValue b);
LXValue px_neg(LXValue a);
LXValue px_not(LXValue a);
LXValue px_eq(LXValue a, LXValue b);
LXValue px_ne(LXValue a, LXValue b);
// M228（第 106 轮）：**成员运算** `x in y` / `x not in y`（运算符门）。
//   判定核心与 contains 族共用一份（runtime.c 的 px_membership_probe）；
//   本对函数只负责**运算符门的诊断归属**（M227 H3：词条不得借用别的门）。
LXValue px_in(LXValue a, LXValue b);
LXValue px_not_in(LXValue a, LXValue b);
LXValue px_lt(LXValue a, LXValue b);
LXValue px_le(LXValue a, LXValue b);
LXValue px_gt(LXValue a, LXValue b);
LXValue px_ge(LXValue a, LXValue b);
LXValue px_and(LXValue a, LXValue b);
LXValue px_or(LXValue a, LXValue b);
LXValue px_bitnot(LXValue a);
LXValue px_bitand(LXValue a, LXValue b);
LXValue px_bitor(LXValue a, LXValue b);
LXValue px_bitxor(LXValue a, LXValue b);
LXValue px_shl(LXValue a, LXValue b);
LXValue px_shr(LXValue a, LXValue b);
LXValue px_ushr(LXValue a, LXValue b);

// ═══ M217（第 96 轮 · 缺陷 309）：移位计数的**唯一实现** ═══
// C11 6.5.7p3/p4 把**两件事**都留成 UB：
//   ① 计数 `E2 < 0` 或 `E2 >= 位宽`；② **左移结果不可表示**（`1LL << 63`）。
// 实测（同一份 C，只换优化档；探针 /tmp/m217/ubproof/ub.c）：
//   `f(1,64)`（运行期移位）  -O0 ⇒ **1**（shl 指令掩码）  **-O2 ⇒ 0**
//   `f(1,65)`                -O0 ⇒ 2                    -O2 ⇒ 0
//   常量 `1LL << 64`         两侧 ⇒ 0（gcc 折叠，并告警 `-Wshift-count-overflow`）
// ⇒ 「三轨一致」只是**恰好**都走 `shl` 指令，与语义无关（同 M216 的结论）。
// 而且**同族的 4 个移位只收口了 1 个**：`px_ushr`/`PXOP_SHRU` 早已显式 `& 63u`
//   （注释明写「与解释器 wrapping_shr 一致」），`<<`/`>>` 却一直是裸移位
//   ⇒ M191/M203/M206/M215 的「同一语义面只收口一处」老病再犯。
//
// 本仓把语义**显式定义**为（三轨同一真相）：
//   · 计数 ∈ [0,63]  ⇒ 正常移位
//   · 计数 >= 64     ⇒ **掩码 `n & 63`**（与本仓既有 `>>>`/`px_ushr` 口径一致，
//                       也是 Rust `wrapping_shl/shr` 的语义 ⇒ **零行为变更**）
//   · 计数 < 0       ⇒ **响亮 R1003**（明显错误；Python `ValueError` / Go panic 同向）
// 左移**一律经 `uint64_t`**：无符号左移的回绕是**良定义**的 ⇒ 连「结果不可表示」
//   那一半 UB 也一并消除（`1 << 63` 仍是 INT64_MIN，但不再是「碰巧」）。
int64_t px_shift_count(int64_t n, const char* what);
int64_t px_shl64(int64_t a, int64_t n);
int64_t px_shr64(int64_t a, int64_t n);
int64_t px_shru64(int64_t a, int64_t n);

// ==================== 容器操作 ====================

LXValue px_index(LXValue obj, LXValue idx);
// M164（第 50 轮 · 缺陷 170）：**迭代专用**索引入口 —— 「位置语义」（dict → 第 i 个键）
//   只属于 for-in / 推导式展开的内部机制，**不再**从用户可见的 `d[i]`（px_index）暴露。
//   实测（本轮修前）：解释轨 `d[0]` 报 R1002，而 VM/C 轨返回**第 0 个键** ⇒ 三轨分叉，
//   而那个位置语义当年（M37）只是为了让 `for k in d` 能用 px_index 遍历。
//   现拆开：`for k in d` 走本入口，`d[i]` 一律 R1002「字典索引键必须是字符串」。
LXValue px_iter_at(LXValue obj, LXValue idx);
// M166（第 52 轮 · 缺陷 176）：迭代长度校验 —— 迭代期间长度 ≠ 进入时快照 ⇒ R1003
void px_iter_ck(LXValue obj, int n0);

// M508（缺陷 1151）：str → C 路径/SQL/argv 的内嵌 NUL 守卫（含 NUL 时响亮拒绝，不按前缀执行）
const char* px_req_path(LXValue v, const char* who);
// M167（第 53 轮 · 缺陷 180）：**解包校验** —— 多变量解包（`for a, b in xs` / 推导式
//   `[k for k, v in xs]`）的被解包值必须是 list/tuple 且长度恰为 N，否则 R1002 同码同文。
//   修前 VM/C 轨落到逐字段 INDEX ⇒ 元素是字符串时报「R1003 字符串索引越界: 1」、
//   长度不足时报「列表索引越界: 1 (len=1)」（VM 轨还少 R1003 前缀），而解释轨报
//   R1002 / 长度不足时**静默给 null** ⇒ 三轨四种行为。
void px_unpack_ck(LXValue item, int n);
// M21/M24：切片 a[start:end] / a[start:end:step]（start/end/step 为 null 表示省略；
// str 按 UTF-8 字符、list/tuple/bytes 取元素；step<0 反向，step=0 报错）
LXValue px_slice(LXValue obj, LXValue start, LXValue end, LXValue step);
void px_index_set(LXValue obj, LXValue idx, LXValue val);
LXValue px_field(LXValue obj, const char* name);
void px_field_set(LXValue obj, const char* name, LXValue val);
void px_list_push(LXValue list, LXValue val);
void px_dict_set(LXValue dict, const char* key, LXValue val);
// M163（第 49 轮 · 缺陷 168/169）：字典**构造**（字面量 / 推导式）的非字符串键 ——
//   从编译两轨的「静默丢弃」改为 R1002（解释轨一直如此），文案与解释轨逐字统一：
//   `字典键必须是字符串，实际是 <类型名>`。
void px_dict_set_checked(LXValue dict, LXValue k, LXValue v);
LXValue px_dict_get(LXValue dict, const char* key);
bool px_dict_has(LXValue dict, const char* key);
int px_len(LXValue v);
// M203（缺陷 243-b）：迭代前的**统一入口** —— 可迭代 ⇒ 长度；否则
//   `R1002 此类型不可迭代: <t>`（修前编译两轨借 px_len ⇒ 报 `len 不支持类型 int`，
//   消息指向用户**从未写过的** `len`）。
int px_iter_prepare(LXValue v);
// 大小写不敏感取 dict 键（HTTP 头等场景；未找到返回 px_null）——M28 起公共
LXValue px_dict_get_ci(LXValue d, const char* key);

// ==================== 调用 ====================

LXValue px_call(LXValue fn, LXValue* args, int nargs);
// 方法调用：obj.method(args...)
LXValue px_method(LXValue obj, const char* name, LXValue* args, int nargs);

// ==================== 内置函数注册 ====================

void px_register_builtins(void);
LXValue px_get_global(const char* name);
void px_set_global(const char* name, LXValue v);
// M107-S2（Issue 35）：VM 轨全局名「稳定指针槽位记忆」——把「按名查找」摊到每处全局访问一次。
//   px_global_resolve_stable：name 必须是**地址稳定**的字符串（BCModule 全局名表 m->G[b] 即
//     编译期常量指针）；首次按名查找后记忆槽位号，其后 O(1) 命中。返回槽位号，-1 = 未定义。
//     ⚠️ 不可用于可能被回收的堆字符串（地址复用会致误命中）——那些调用方继续用 px_get_global。
//   px_global_at：按槽位号取值（持 g_globals_mu 读锁拷贝，语义同 px_get_global 的取值部分）。
int     px_global_resolve_stable(const char* name);
LXValue px_global_at(int gi);
void px_args_init(int argc, char** argv);

// ==================== M19 P1：AES / XML / zip ====================
// 实现文件：runtime_aes.c（mbedtls）、runtime_xml.c、runtime_zip.c（miniz）
LXValue bi_aes_encrypt(LXValue* args, int nargs, void* ctx);
LXValue bi_aes_decrypt(LXValue* args, int nargs, void* ctx);
LXValue bi_aes_gcm_encrypt(LXValue* args, int nargs, void* ctx);
LXValue bi_aes_gcm_decrypt(LXValue* args, int nargs, void* ctx);
// M72-S4（Issue 13 GAP-BIN-1）：AES bytes 版（二进制安全，去 utf8/NUL 限制）
LXValue bi_aes_encrypt_bytes(LXValue* args, int nargs, void* ctx);
LXValue bi_aes_decrypt_bytes(LXValue* args, int nargs, void* ctx);
LXValue bi_aes_gcm_encrypt_bytes(LXValue* args, int nargs, void* ctx);
LXValue bi_aes_gcm_decrypt_bytes(LXValue* args, int nargs, void* ctx);
// M83-S2（Issue 20 GAP-AES-1）：AES-ECB（PKCS7，无 IV）——hex 版（aes_encrypt_ecb/aes_decrypt_ecb）
//   供文本互通场景（与 Go crypto/aes NewCipher 块加密逐字节一致，openssl enc -aes-128-ecb 可对拍）；
//   微信网关媒体全链路 AES-128-ECB 二进制（CDN 下载→ECB 解密→上传）走 _bytes 版。
LXValue bi_aes_encrypt_ecb(LXValue* args, int nargs, void* ctx);
LXValue bi_aes_decrypt_ecb(LXValue* args, int nargs, void* ctx);
LXValue bi_aes_encrypt_ecb_bytes(LXValue* args, int nargs, void* ctx);
LXValue bi_aes_decrypt_ecb_bytes(LXValue* args, int nargs, void* ctx);
LXValue bi_xml_parse(LXValue* args, int nargs, void* ctx);
LXValue bi_xml_escape(LXValue* args, int nargs, void* ctx);
LXValue bi_xml_unescape(LXValue* args, int nargs, void* ctx);
// M24：xml_build(node) → str（与 xml_parse 结构对称的 XML 生成）
LXValue bi_xml_build(LXValue* args, int nargs, void* ctx);
LXValue bi_zip_pack(LXValue* args, int nargs, void* ctx);
LXValue bi_zip_unpack(LXValue* args, int nargs, void* ctx);

// ==================== M22 P1：WebSocket（RFC 6455） ====================
// 实现文件：runtime_ws.c（mbedtls sha1 握手 + 帧协议 + 连接注册表）
LXValue bi_ws_serve(LXValue* args, int nargs, void* ctx);
LXValue bi_ws_connect(LXValue* args, int nargs, void* ctx);
// M38：ws_connect_auto(url, reconnect_ms) → conn（断线自动重连）
LXValue bi_ws_connect_auto(LXValue* args, int nargs, void* ctx);
LXValue bi_ws_send(LXValue* args, int nargs, void* ctx);
// M34：ws_broadcast(data) → int（向全部活跃连接群发）
LXValue bi_ws_broadcast(LXValue* args, int nargs, void* ctx);
LXValue bi_ws_recv(LXValue* args, int nargs, void* ctx);
LXValue bi_ws_close(LXValue* args, int nargs, void* ctx);
LXValue bi_ws_ping(LXValue* args, int nargs, void* ctx);
// M235：ws 连接元信息（握手 path / 请求头 / 对端地址）
LXValue bi_ws_conn_path(LXValue* args, int nargs, void* ctx);
LXValue bi_ws_conn_peer(LXValue* args, int nargs, void* ctx);
LXValue bi_ws_conn_header(LXValue* args, int nargs, void* ctx);
// M26：内置自动心跳（定时 ping + 死链检测）
LXValue bi_ws_heartbeat(LXValue* args, int nargs, void* ctx);
// M23d P1：RSA 非对称加密（实现 runtime_rsa.c）
LXValue bi_rsa_gen_key(LXValue* args, int nargs, void* ctx);
LXValue bi_rsa_encrypt(LXValue* args, int nargs, void* ctx);
LXValue bi_rsa_decrypt(LXValue* args, int nargs, void* ctx);
LXValue bi_rsa_sign(LXValue* args, int nargs, void* ctx);
LXValue bi_rsa_verify(LXValue* args, int nargs, void* ctx);
// M83-S3（Issue 17 GAP-ED25519-1）：ed25519 签名/验签（RFC8032，tweetnacl；实现 runtime_ed25519.c）
LXValue bi_ed25519_sign(LXValue* args, int nargs, void* ctx);
LXValue bi_ed25519_verify(LXValue* args, int nargs, void* ctx);
// M103-S2b（Issue 29 GAP-ED25519-2）：ed25519_keygen 密钥对生成
LXValue bi_ed25519_keygen(LXValue* args, int nargs, void* ctx);
// M103-S2d（Issue 30 GAP-IMG）：图片解码/缩放/JPEG 编码（stb；实现 runtime_image.c）
LXValue bi_img_decode(LXValue* args, int nargs, void* ctx);
LXValue bi_img_scale(LXValue* args, int nargs, void* ctx);
LXValue bi_img_encode_jpeg(LXValue* args, int nargs, void* ctx);
// M451（951）：图像五内建（O(N) 像素原语；契约见 runtime_image.c 末尾）
LXValue bi_img_crop(LXValue* args, int nargs, void* ctx);
LXValue bi_img_flip(LXValue* args, int nargs, void* ctx);
LXValue bi_img_rotate(LXValue* args, int nargs, void* ctx);
LXValue bi_img_blend(LXValue* args, int nargs, void* ctx);
LXValue bi_img_round(LXValue* args, int nargs, void* ctx);
// M452（952）：字体渲染（stb_truetype v1.28；实现 runtime_font.c；须重烘）
LXValue bi_font_load(LXValue* args, int nargs, void* ctx);
LXValue bi_font_metrics(LXValue* args, int nargs, void* ctx);
LXValue bi_font_text_size(LXValue* args, int nargs, void* ctx);
LXValue bi_font_render(LXValue* args, int nargs, void* ctx);
LXValue bi_font_close(LXValue* args, int nargs, void* ctx);
// M83-S4（Issue 18 GAP-RSA-1）：RSA PKCS1v15-SHA256 标准签名（PEM 入参，DigestInfo 自动封装；实现 runtime_rsa.c）
LXValue bi_rsa_sign_pkcs1v15_sha256(LXValue* args, int nargs, void* ctx);
LXValue bi_rsa_verify_pkcs1v15_sha256(LXValue* args, int nargs, void* ctx);
LXValue ws_conn_worker(LXValue* args, int nargs, void* ctx);
const char* px_val_cstr(LXValue v);
// ═══ M194（第 72 轮 · 缺陷 222）：native 参数的**类型守卫**统一入口 ═══
//   修前多处「形参 ≥2、只查了个数或只查首参」，其余实参直接进 `int_val()` / `val_cstr()`：
//     · `int_val` 对 float **静默截断** ⇒ `read_at(p, 1.5, 3)` == `read_at(p, 1, 3)`；
//       更糟的是 `args[i].as.i`（h3 族）—— float 的**位模式**被当整数读（0x3FF8… ⇒ 4609434218613702656）；
//     · `val_cstr` 对 int/容器 **静默串化** ⇒ `s3_get(1,2,3,4,5)` 变成对 endpoint "1" 的请求。
//   三轨一致 ⇒ 用户拿到的是**静默错值**（与 M189 修掉的 `bytes_get(b, 1.5)` 同族）。
//   统一文案：`R1002: <函数> 的 <参数> 需要<类型>，实际是 <t>`（与 M179/M189 同族）。
int64_t px_arg_int(LXValue v, const char* fn, const char* pname);
// M198（§6.8 推广）：**时长**形参 —— 接受 int|float；`px_arg_dur_ms` 向上取整到 ms（绝不早于请求），
//   `px_opt_dur_ms` 用于 opts 字典字段（存在即校验：数值取用 / null 未提供 / 其它类型 R1002）。
//   跨 TU 使用（runtime_h3.c / runtime_ws.c …）⇒ 必须非 static + 在此声明。
int64_t px_arg_dur_ms(LXValue v, const char* fn, const char* pname);
int64_t px_opt_dur_ms(LXValue opts, const char* key, const char* fn, int* has);
const char* px_arg_str(LXValue v, const char* fn, const char* pname);
const char* px_arg_strbytes(LXValue v, const char* fn, const char* pname);
// M509 补（m191/m192 静态判据 §6）：需要「指针 + 全部字节长度」的 STR 实参统一走这里，
//   避免在 builtin 体内直接读 `args[i].as.obj->as.str.len`（扫描器按 CONT 使用判「缺类型检查」，
//   而实际检查在 px_arg_str 里 —— 拿 helper 让检查与读取同处，判据与实现都不再分家）。
const char* px_arg_str_len(LXValue v, const char* fn, const char* pname, int* out_len);
LXObject* px_arg_dict(LXValue v, const char* fn, const char* pname);

// ==================== 输出 ====================

void px_print_value(LXValue v, bool newline);
// M240（修复 (d)）：运行时的**带大小头**分配器，导出给 runtime_ws.c 用 ——
//   `PxConn` 必须「谁创建谁能释放」同口径：runtime.c 的 5 处用 xmalloc，
//   runtime_ws.c 的 5 处（ws_conn_worker / wss 客户端 ×2 / ws_connect / ws_auto_reconnect）
//   也必须用 xmalloc，否则释放点（px_conn_owner_free / px_conn_release）的 xfree
//   会对 malloc 指针做减法 ⇒ 野指针（M235s1 缺陷 354 的镜像面，实测 SIGSEGV 在
//   px_conn_free_res 的字段读取上）。
void* xmalloc(size_t n);
void xfree(void* p);
char* px_to_string(LXValue v);  // 返回**运行时自有**的线程局部缓冲（每次调用覆盖；调用方**不得** xfree）
const char* px_tostr_n(LXValue v, int* out_len);  // M185：同上，并给出**字节长**（含内嵌 NUL 不截断）
int px_unicode_len(const char* s);

// ==================== 并发原语（M4.2） ====================

// 通道：px_chan_create(cap) —— cap=0 无缓冲（rendezvous），cap>0 有缓冲
LXValue px_chan_create(int cap);
LXValue px_chan_send(LXValue ch, LXValue v);  // 阻塞发送（满则等待，关闭报错）
LXValue px_chan_recv(LXValue ch);             // 阻塞接收（空则等待，关闭且空报错）
bool px_chan_try_recv(LXValue ch, LXValue* out); // 非阻塞尝试（select 用）
bool px_chan_try_send(LXValue ch, LXValue v);    // M93-S3：非阻塞发送（满/无接收者 false）
void px_chan_close(LXValue ch);               // 关闭：唤醒等待者
bool px_is_chan(LXValue v);

// ==================== 锁原语（M13：mutex / rwlock） ====================
// 互斥锁：同一时刻一个持有者；读写锁：多读者并行 + 写优先（防读饿死写）
LXValue px_mutex_create(void);
LXValue px_mutex_lock(LXValue m);
LXValue px_mutex_unlock(LXValue m);
LXValue px_mutex_try_lock(LXValue m);   // 成功 true / 失败 false
// 第 15 轮诊断（缺陷 86）：悬垂锁对象现场抓拍（runtime.c 定义；命中即打印并 abort）
void px_dbg_obj_check(LXObject* o, LXType want, const char* where);
void px_dbg_mutex_check(LXObject* o, const char* where);
void px_dbg_rwlock_check(LXObject* o, const char* where);
LXValue px_rwlock_create(void);
LXValue px_rwlock_rlock(LXValue m);
LXValue px_rwlock_runlock(LXValue m);
LXValue px_rwlock_wlock(LXValue m);
LXValue px_rwlock_wunlock(LXValue m);
LXValue px_rwlock_try_rlock(LXValue m);
LXValue px_rwlock_try_wlock(LXValue m);
bool px_is_mutex(LXValue v);
bool px_is_rwlock(LXValue v);

// spawn：在线程中执行 px_func(fn, args, nargs)，args 由运行时拷贝（调用后可释放）
void px_spawn(LXFuncPtr fn, LXValue* args, int nargs);
// M89-S3-B5：带上下文 spawn（VM PX_FUNC=px_vm_entry 需 ctx=PxVMFunc* 定位字节码函数；
//   旧 C 编译产物 ctx=NULL —— px_spawn_name 透传 func.ctx）
void px_spawn_ctx(LXFuncPtr fn, void* ctx, LXValue* args, int nargs);
// M53-S3：外部裸线程（QUIC/H3 托管连接线程）纳入并发 GC（enter 注册/leave 注销）
void px_gc_thread_enter(void);
void px_gc_thread_leave(void);
// 通用入口：spawn 函数名（由 codegen 调用 px_spawn_name）
void px_spawn_name(const char* fname, LXValue* args, int nargs);
// M93-S2：spawn 错误隔离点（coro worker 复用 spawn_thread 的 setjmp 隔离语义）。
//   begin 正常返回 1（捕获点已装）；错误 longjmp 回 → 返回 0（协程异常终止）。
int  px_spawn_isolate_begin(void);
void px_spawn_isolate_end(void);
// M116（qg-issue 71 D7）：上一次 px_spawn_isolate_begin 作用域内是否发生运行时错误
//   （TLS；由 runtime.c 在 longjmp 落点置位）。**不要用 begin 的返回值判断** ——
//   跨编译单元的 returns_twice 语义不可靠（同 M96-S2 教训），实测错误路径下
//   `if (px_spawn_isolate_begin())` 可能仍走真分支。
int  px_isolate_errored(void);
// M120（qg-issue 76 E1/E2）：隔离计数 + 退出码修正 + 隔离落点记录（详见 runtime.c）。
void px_coro_err_note(const char* where);
#ifdef _WIN32
// M538 · 缺陷 1069（W55-A）：Windows 真机上「协程内 longjmp 回隔离点」以 0xC0000028
//   （STATUS_BAD_STACK）打死整个进程 ⇒ 改走 Win32 SEH：px_error 在协程上下文里
//   RaiseException(PX_CORO_EXC)，由 runtime/coro.c 的 __try/__except 在同一栈上接住。
//   Linux/其它平台路径不变（longjmp）。收尾走同一份函数 + 同一款文案（三轨同文不变式）。
#define PX_CORO_EXC 0xE0000001u
void px_coro_isolate_after_exception(void);   // SEH 捕获后的收尾（= longjmp 落点那段逻辑）
#endif
int  px_coro_err_count(void);
int  px_exit_code_final(int code);
// 应用层消费一次隔离错误（handler/middleware → 500 的边界调用；消费后不计入退出码）。
void px_coro_err_consume(void);
// M93-S2：GC 暂停信号屏蔽原语（coro.c 临界区用；屏蔽 SIG_GC_STOP → 持锁临界区
//   不被 STW 打断 → GC executor 标记协程表拿锁不与其死锁）。
void px_gc_block_stop_sig(sigset_t* old);
void px_gc_unblock_stop_sig(const sigset_t* old);
/* W14（2026-12-01）：协作式 STW 的「阻塞等待」登记。
 *   用途：线程要进入一个不会分配/不会碰堆的阻塞等待（条件变量、等锁）时，把它们
 *   登记出来 —— 采集器据此把该线程当作「已停」并扫它的栈，而不是 5s 超时放弃本轮回收。
 *   纪律：必须在**真正阻塞前** enter、**返回后立刻** leave；leave 不做就地停车
 *   （返回时可能仍持有互斥量），只自增序号 —— 序号变了 ⇒ 采集器本轮放弃 sweep。 */
void px_gc_block_enter(void);
void px_gc_block_leave(void);

// ==================== M93-S3：阻塞原语让出桥（协程登记 + 唤醒） ====================
// 设计（docs/M93_PLAN.md D3/D4，路线 B）：阻塞 native（chan/mutex/rwlock/sleep）在
//   VM 解释循环（CALL/CALLM）被预检拦截 —— 协程上下文里先走 try 变体，失败则把
//   当前协程登记到对象等待链表并让出（worker 不阻塞、继续取下一协程），条件满足
//   后由唤醒方摘链入就绪队列 → 协程恢复重试 try。非协程上下文（主线程 / 逃生舱
//   pthread / 嵌套 native 回调）返回 0 → 调用方走原 pthread 阻塞路径（语义零变化）。
// 返回码约定（各 wait 函数）：0 = 不在协程上下文（走原阻塞）；1 = 已登记并让出；
//   2 = 条件已满足（调用方重新 try）。
#define PX_CORO_WAIT_BLOCKED 1   // 已登记让出（worker 继续取下一协程）
#define PX_CORO_WAIT_RETRY    2   // 条件已满足，重新 try
int  px_coro_active(void);                          // 当前线程是否在协程上下文
int  px_coro_chan_send_wait(LXValue ch);            // try_send 失败后登记 send 等待
int  px_coro_chan_recv_wait(LXValue ch);            // try_recv 失败后登记 recv 等待
int  px_coro_mutex_wait(LXValue m);                 // try_lock 失败后登记 lock 等待
int  px_coro_rwlock_wait_r(LXValue m);              // try_rlock 失败后登记 rlock 等待
int  px_coro_rwlock_wait_w(LXValue m);              // try_wlock 失败后登记 wlock 等待
int  px_coro_sleep_us(long long us);                // 协程 ctx：登记定时器让出；否则 0
// 唤醒原语（runtime.c 在对象锁内摘链 → 解锁后 wake；协程恢复后重试 try 成功）
struct PxCoro* px_coro_take_waiter(struct PxCoro** head);  // 摘链首节点（调用方持对象锁）
void           px_coro_wake(struct PxCoro* c);             // 入就绪队列（内部 g_coro_mu）
// 阻塞 native 识别（vm.c CALL 预检用）：fn 为 sleep/sleep_us 返回类型码，否则 0
#define PX_BLK_NONE 0
#define PX_BLK_SLEEP_MS 1
#define PX_BLK_SLEEP_US 2
int px_native_blocking_kind(LXValue fn);
// M96-S2：阻塞网络 native offload 识别（vm.c CALL 预检用）。命中名单（C 层全协议
//   阻塞桥：http_get/tcp_recv 等客户端网络，M94 抢占救不了）返回 1，否则 0。
//   按 native 名字匹配（as.native.name，跨文件安全 —— ws 在 runtime_ws.c）。名单在
//   runtime.c 维护（S2 试点 http_get/tcp_recv；S3 扩全集）。
int px_native_offload_kind(LXValue fn);
// M96-S2：offload 提交（coro.c 定义；vm.c CALL 预检调）。协程 ctx：打包任务入外包
//   执行线程池 + 协程登记 offload 等待（c->off_task/off_dst）→ 返回 PX_CORO_WAIT_BLOCKED
//   （调用方让出，pc 不回退）。失败（非协程 ctx / 内存）→ 0（调用方落 px_call 直调）。
//   args 数组所有权转移给任务（外包线程执行完释放）；调用方不得再 free。
int px_coro_offload_submit(LXValue fn, LXValue* args, int nargs, int dst);

// select：阻塞等待任一通道可接收（返回索引），chan 活动后由运行时自动唤醒
int px_select_wait_any(LXValue* chans, int n);
// select 休眠（无 else 分支时循环等待）
void px_select_wait(void);
// 通道活动通知（send/recv/close 后调用，唤醒 select）
void px_select_signal(void);

// ==================== 运行时错误 ====================

void px_error(const char* fmt, ...) __attribute__((noreturn));
// M96-S2：受保护 native 调用（offload 外包线程用）。setjmp 在本函数内消化 longjmp：
//   px_call → px_error → longjmp 回本函数 setjmp → return 1（错误已打印现场，errbuf
//   带回本线程最后一次 px_error 文本）。调用者只见普通一次返回（0=成功 *out 有效；
//   1=px_error 被捕获）—— 无跨函数 returns_twice 语义泄漏（gcc 对「包装 setjmp 的
//   helper 返回后分支」优化不可靠：最小复现 -O1/-O2 下调用者把 helper 返回 0 误判为
//   真 → 死循环/段错误 → 必须同函数消化，不把 setjmp 分支暴露给跨编译单元调用者）。
int px_native_call_capture(LXValue fn, LXValue* args, int nargs,
                           LXValue* out, char* errbuf, int errbuf_sz);
// M72-S2（Issue 10 D1）：编译产物运行时 .px 源位置追踪——cg 在每条可执行语句前
// 生成 px_srcline(<源行>) 调用、每个用户函数入口生成 px_srcfunc("<函数名>")；
// px_error 打印最近位置 → 运行时错误带源行号（AI 一次定位）。线程局部（spawn
// 各协程独立追踪当前位置，S3 隔离用）。
void px_srcline(int line);
void px_srcfunc(const char* name);
// M407（缺陷 794）：语句级「函数名 + 行号」一次写入（见 runtime.c 注释）
void px_srcpos(const char* fn, int line);

// M116（qg-issue 71 D7）：handler/middleware 运行时错误的标准 500 响应值
//   （dict {status:500, body:...}，route_normalize 认得）。kind=3 → middleware 文案。
//   协程轨（px_serve_route_done/px_serve_mw_done）与同步轨（runtime_route.c 的
//   px_native_call_capture 捕获分支）共用，保证两条路径响应一致。
LXValue px_serve_error_resp(int kind);

// ==================== GC（M8：值对象自动释放） ====================
// 保守标记-清除：所有 LXObject 注册到全局对象表，分配累计超阈值自动触发回收。
// 根集合 = 全局表 + 当前线程栈（保守扫描）+ 暂存根（刚创建对象）。
// 并发（spawn 线程活跃）时自动跳过回收（保持正确性），线程全部退出后自动恢复。
void px_gc_collect(void);
// ISSUE28-B1：请求间/空闲安全点回收（多线程服务模式延迟 GC 的触发点；单线程零开销）
void px_gc_poll(void);
// 返回 GC 次数；live 输出当前存活对象数，total 输出累计回收对象数
int px_gc_stats(int* live, int* total);
// M208 诊断辅助：槽值是否为堆对象（g_type_is_obj 表在 runtime.c 私有；供 coro.c/vm.c 诊断用）
int px_dbg_val_is_obj(LXValue v);
// M92 精确 GC（退役整栈保守扫描）：precise/conservative 双模式 + native 桥根登记。
//   px_gc_set_precise(1) = precise（VM 轨产物 main 调用；根=全局槽+VM 帧槽+TLS 登记根栈，
//     跳过整 C 栈保守扫描）；0 = conservative（默认；C 轨逃生舱产物，保持旧行为）。
//   px_root_push/pop 界定登记作用域（native 桥入口/出口配对）；px_root_keep/PX_KEEP 登记
//     跨「可能触发 GC 的调用」的局部 LXValue 引用（args 指向对象无需登记——调用者帧槽/
//     上层根已保护；冗余登记无害，漏登记 = GC 误回收 use-after-free）。
void px_gc_set_precise(int precise);
void px_root_push(void);
void px_root_pop(void);
void px_root_keep(const LXValue* v);
// M208（缺陷 269）：**原子**「开作用域 + 登记」—— 构造与登记之间不得有安全点（见 runtime.c 注释）。
//   惯用法 `px_root_push(); PX_KEEP(x);` 有「并发 GC 恰好在本线程两语句之间暂停」的未登记窗口，
//   并发档（多协程/多线程）+ 高 GC 频率下必现 use-after-free。**新代码一律用本函数。**
void px_root_push_keep(LXValue v);
#define PX_KEEP(v) px_root_keep(&(v))
// M170（缺陷 188/187 同族）：登记栈的「记录 / 还原」——两个用途：
//   ① **隔离点 longjmp 落点**：longjmp 不展开 C 帧，被跳过的登记会变成**野根**
//      （指向已释放对象）⇒ 落点必须先 px_root_depth 记录、longjmp 后 px_root_restore 收缩。
//   ② **多出口函数**（如 QPACK 解码：循环内十余个早退分支）：与其在每个出口手动 pop，
//      不如记录进入深度、所有出口一律 restore —— 语义 = 「本函数登记的根一条不留」，
//      且**天然不会与调用者的登记混淆**（restore 只收缩、不扩张）。
//   ⚠️ 与 push/pop 的区别：push/pop 是**帧式**（POP 弹到本帧起点），depth/restore 是
//      **深度式**（不建帧，只截断）。混用时：本函数**不要**再调 px_root_pop，否则会弹掉
//      调用者的帧、把别人登记的根一并释放（= 提前回收 ⇒ use-after-free）。
int  px_root_depth(int* marks_out);
void px_root_restore(int roots_depth, int marks_depth);
// M170 收尾修订：**隔离点（setjmp/longjmp）专用**归还 API。
//   为什么不能复用上面两个（现场实测两条硬约束）：
//     ① 记录值若放**栈局部**，longjmp 后会读到垃圾（实测 marks_depth=-1811936416）⇒
//        根栈深度被设成负数 ⇒ 下一次 px_root_push 越界写 ⇒ SIGSEGV；
//     ② 收缩 **marks 栈**会误伤同一线程上其它协程（M93 帧协程 M:N 交替/迁移）⇒ pop 弹错 mark。
//   ⇒ 本 API 把记录放 TLS（哨兵 -1 = 本线程无记录即不动作），且**只收缩根栈**。
void px_root_iso_mark(void);
void px_root_restore_iso(void);


// ==================== M28 P1：路由表 + 中间件（runtime_route.c） ====================
typedef struct PxHttpOut PxHttpOut;   // M53-S2：HTTP 输出抽象（结构体定义见下方 M27 段）
LXValue bi_route(LXValue* args, int nargs, void* ctx);
LXValue bi_middleware(LXValue* args, int nargs, void* ctx);
// M31 限流（M33 供 per-route 限流使用）：true 放行 / false 超限
int px_rate_limit_try(const char* key, long long max, long long window_sec);
// M35：访问日志落盘路径 + Alt-Svc 通告（runtime.c 定义，runtime_route.c 引用）
extern char g_px_access_log[1024];
extern char g_px_alt_svc[256];
// M35：HTTP/2 最小服务端（runtime_h2.c）：h2c Upgrade + HPACK + 帧层
// M516：真帧循环 → 公共管道（prior-knowledge / h2c 升级两条入口）
void px_h2_serve_prior(void* c);
void px_h2_serve_upgrade(void* c, LXValue req);
// M517：h2 over TLS（ALPN 协商到 h2）：读 24 字节前导 → 帧循环；不匹配 ⇒ GOAWAY(PROTOCOL_ERROR)
void px_h2_serve_alpn(void* c);
// M516：h2 请求接入桥（runtime.c）——与 H3 同形，version="HTTP/2"
void px_http_dispatch_h2(PxHttpOut* pout, LXValue req, int client_keep_alive);
void px_http_dispatch_h2_pre(PxHttpOut* pout, LXValue req, int client_keep_alive);
// M33：结构化访问日志（stderr + 落盘 + 轮转；runtime_route.c 的 per-route 429 共用）
void px_access_log(const char* fmt, ...);
// M509（D1200）：结构化记录 —— 客户端可控字段内部转义（普通行空格/换行可见化，JSON 合法化）。
//   suffix 可为 NULL（如 "(pre_handler:auth)"）。
void px_access_log_rec(long long ts, const char* remote, const char* method, const char* path,
                       int status, long long bytes, const char* req, const char* suffix);
// 路由表非空？（决定 px_serve 是否走路由优先）
int px_route_has(void);
// 匹配路由并执行中间件链 + handler，发送响应。返回 0=未匹配 / 1=已处理 / 2=已拆段
// （route VM handler 已协程化，调用方须释放 worker，完成回调投回续处理）。
// out 为 PxHttpOut*（M53-S2：HTTP/1.1 与 HTTP/3 共用输出抽象）；async_ok=1 允许
// route VM handler 拆段异步执行（仅 px_serve HTTP/1.1 池 worker 传 1；H3/非 VM 零变化）。
int px_route_try_dispatch(PxHttpOut* out, LXValue req, const char* method, int head_only,
                          int keep_alive, const char* req_id, int async_ok);
// M98-S2a：route handler 返回值 → 归一化 + 响应发送 + 访问日志（段2）。
//   同步路径（px_route_try_dispatch 内 px_call 后）与协程续处理（px_serve 续 worker
//   从挂起表取回 stage2 后）共用 —— 保证 async/sync 响应语义逐字节一致。
void px_route_respond(PxHttpOut* out, LXValue req, const char* method, int head_only,
                      int keep_alive, const char* req_id, LXValue resp);
// M100（runtime_route.c 定义）：middleware 短路响应（归一化 + respond + (middleware)
//   访问日志）—— 同步短路（px_route_try_dispatch 内）与协程续处理段2（kind=3）共用，
//   保证 async/sync 短路响应语义逐字节一致。
void px_route_mw_short_respond(PxHttpOut* out, LXValue req, const char* method,
                               int head_only, int keep_alive, const char* req_id,
                               LXValue resp);
// M98-S2a/S2b（runtime.c 实现）：px_serve route/vhost handler 挂起登记 + 帧协程 spawn。
//   命中 VM handler（handler.type==PX_FUNC && fn==px_vm_entry）且连接在 px 挂起
//   注册表（stage 0）→ stage=1 + kind/vroot 记录 + req 入 GC 根 + px_coro_spawn_ex
//   (handler, hargs, nargs, done) → 返回 1（调用方返回 DEFER）；否则返回 0（调用方走
//   原同步直调路径）。kind=0 route（段2 px_route_respond）/ 1 vhost（段2 respond 或
//   null 回退续管道）。
int px_pxserve_defer(PxHttpOut* out, LXValue req, LXValue handler, LXValue* hargs, int nargs,
                     int kind, const char* vroot, int head_only, int keep_alive,
                     const char* req_id);
// M100（runtime.c 实现）：middleware 链 defer 登记 + spawn 首段。调用点 runtime_route.c
//   px_route_try_dispatch —— middleware 链全 VM（每段 PX_FUNC 且 fn==px_vm_entry）且
//   handler 亦 VM 且 async_ok 时启用：链状态机逐段帧协程（null → 推进下一 middleware /
//   全 null → handler 段 / 非 null → 短路 kind=3 段2）。mws[0..mw_count) 链快照 +
//   handler/params 入 PxPend GC 根。返回 1 = 已登记+已 spawn 首段（调用方返回 DEFER/2）；
//   0 = 退回原同步直调路径（非 px_serve 连接 / 槽忙 / 无协程内核）。
int px_pxserve_mw_defer(PxHttpOut* out, LXValue req, LXValue handler, LXValue params,
                        LXValue* mws, int mw_count, int head_only, int keep_alive,
                        const char* req_id);
// M98-S2a：px 连接挂起表 GC 补标（gc 标记期调用；同 http_pend_gc_mark）
void px_pxserve_pend_gc_mark(void);
// M28 P1：SQLite 绑定（runtime_sqlite.c）
LXValue bi_sqlite_open(LXValue* args, int nargs, void* ctx);
LXValue bi_sqlite_exec(LXValue* args, int nargs, void* ctx);
LXValue bi_sqlite_query(LXValue* args, int nargs, void* ctx);
LXValue bi_sqlite_close(LXValue* args, int nargs, void* ctx);
LXValue bi_sqlite_escape(LXValue* args, int nargs, void* ctx);
LXValue bi_sqlite_last_insert_rowid(LXValue* args, int nargs, void* ctx);
LXValue bi_sqlite_changes(LXValue* args, int nargs, void* ctx);   // M439（缺陷 919）
// M28 P1：时间时区 + cron（runtime.c 内实现）
LXValue bi_time_format(LXValue* args, int nargs, void* ctx);
LXValue bi_time_parse(LXValue* args, int nargs, void* ctx);
LXValue bi_tz_offset(LXValue* args, int nargs, void* ctx);
LXValue bi_cron(LXValue* args, int nargs, void* ctx);

// ==================== M27 P0：服务端 TLS / PxConn 连接抽象 ====================
// PxConn 统一明文/TLS 连接（px_serve / sse_serve / ws_serve 服务端用）：
// TLS 成员用 void* 保持 runtime.h 不依赖 mbedtls 头文件（runtime.c 内转型使用）。
typedef struct PxConn {
    int fd;
    int is_tls;        // 1 = TLS（已握手）
    int alpn_h2;       // M517：ALPN 协商结果 == "h2"（仅 px_serve 轨 + 非 --no-h2 构建可能为 1）
    void* ssl;         // mbedtls_ssl_context*
    void* conf;        // mbedtls_ssl_config*
    void* ctr_drbg;    // mbedtls_ctr_drbg_context*
    void* entropy;     // mbedtls_entropy_context*
    void* own_pk;      // M101: per-连接服务端私钥副本（mbedtls_pk_context*，RSA clone；
                       //      多 worker 并发握手消除共享 g_srv_key 签名 data race；
                       //      owned=1 时 px_conn_close 释放）
    void* own_pk_sni;  // M101: SNI 命中的 per-连接私钥副本（mbedtls_pk_context*，若有；
                       //      px_sni_cb 内 clone；owned=1 时 px_conn_close 释放）
    unsigned char rbuf[16384]; // TLS 读缓冲（SSL_read 一次可多读）
    int rlen, roff;
    // ── M288（缺陷 501）：握手「残余字节」的交还缓冲 ──
    //   病灶：`ws_read_http_header*` 找到头结束的 `\r\n\r\n` 之后，把**同一次读入**
    //   的其余字节整块丢弃（`buf[header_end]=0; *out_len=header_end`）。而 RFC 6455 允许
    //   两种常见的「同段到达」：① 服务端把 101 与首帧合并发出；② 客户端在升级请求之后
    //   立即发首帧（不等 101）。两种情形都会让**首帧**与头部落在同一次读里 ⇒ 静默丢弃
    //   ⇒ 帧流从第一个字节就错位（实测：m236 负载档 7.5%；最小复现夹具 split/combined
    //   对照下 **100%**：combined ⇒ ws_recv 拿不到首帧）。
    //   修法：**不丢弃** —— 交还到 `pb`，由 `px_conn_read` 在触碰 fd/TLS **之前**优先消费
    //   （明文与 TLS 同一条路径）。仅在真存在残余时分配 ⇒ 常规连接零额外开销/零额外内存。
    //   ⚠️ 与 `rbuf` 的分工：`rbuf` = TLS「一次多读」的读前缓冲（`is_tls` 专用）；
    //      `pb` = 上层协议交还的字节（两种传输都用，且**逻辑上更早**）。
    char* pb;                // 残余字节（xmalloc；无残余 = NULL）
    int pb_len, pb_off;      // 有效长度 / 已消费偏移
    int closed;        // 连接已关闭（px_conn_close 置 1；对象保留避免并发 use-after-free）
    int owned;         // M32：1 = ssl/conf/ctr_drbg/entropy 独立 malloc（px_conn_close 释放）；
                       //      0 = 指向外部 HttpsSession（wss 客户端，由 px_https_close_ex 释放）
    // ── M235（缺陷 353）：引用计数 —— 「关闭」与「并发使用」的竞态收口 ──
    //   病灶：px_conn_close 会 mbedtls_ssl_free + free(c->ssl)，而 px_conn_read/write 只在
    //   **入口**检查 c->closed ⇒ 检查通过后另一线程 close ⇒ 继续用已释放的 ssl ⇒ SIGSEGV
    //   （实测崩在 mbedtls_debug_print_msg 读 ssl->conf；核心栈
    //    mbedtls_ssl_read ← px_conn_read ← ws_read_frame ← bi_ws_recv ← ws_conn_worker）。
    //   契约：**任何访问 c->ssl 的路径必须先 px_conn_acquire() 成功**，用完 px_conn_release()。
    //   `refs` 是**使用者**计数（不含创建者）—— 这样 close 时若无人正在读写就立即释放资源，
    //   与原行为一致；只有「确有使用者在阻塞读」时才把释放推后到它退出。
    pthread_mutex_t mu;      // 只保护 refs/closed/pending_free/freed（不覆盖 IO）
    int refs;                // 使用中（acquire）计数
    int pending_free;        // close 时有使用者在 ⇒ 等最后一个 release 执行资源释放
    int freed;               // TLS 资源 + fd 已释放（幂等闸门）
    int obj_free_pending;    // 创建者已放手 ⇒ 最后一个 release free 对象
    int obj_freed;           // M240：对象 free 闸门（与 freed 对称)
    int res_done;            // M240：px_conn_free_res 已完成
} PxConn;

// 初始化（fd 上做 TLS 握手若服务端 TLS 已注册；失败返回 -1）
int px_conn_init(PxConn* c, int fd);
ssize_t px_conn_read(PxConn* c, void* buf, size_t n);
ssize_t px_conn_write(PxConn* c, const void* buf, size_t n);
void px_conn_close(PxConn* c);
// M235（缺陷 353）：引用计数 API（语义见 PxConn 注释）
int  px_conn_acquire(PxConn* c);      // 1 = 拿到引用（可安全访问 ssl）；0 = 已关闭/已释放
void px_conn_release(PxConn* c);      // 释放引用（归零时执行挂起的资源释放 / 对象 free）
void px_conn_owner_free(PxConn* c);   // 仅对象创建者：close + 释放对象（有使用者在则延后）
// M288（缺陷 501）：把「已读入但属于后续协议层」的字节交还连接 —— `px_conn_read` 优先消费。
//   语义 = **前插**（这些字节在逻辑上早于尚未读入的任何数据）。n==0 / data==NULL 为 no-op。
void px_conn_pushback(PxConn* c, const void* data, size_t n);
// 当前线程正在处理的连接（px_px_send 等旧 fd 接口自动转发 TLS 写）
extern __thread PxConn* g_cur_conn;
// 在途请求数（px_serve/sse_serve/ws_serve 连接线程计数；优雅关闭等待归零）
extern volatile int g_px_inflight;
// M376（缺陷 659）：优雅关闭标志。原为 runtime.c 内 static，runtime_ws.c 的 ws_serve
//   循环看不见 ⇒ 只能靠 shutdown(listen_fd) 唤醒裸 accept，而 shutdown 会让内核
//   accept 队列里「已建连未 accept」的连接被 close 时 RST。改为跨 TU 可见后，
//   各 serve 循环改由 poll 超时唤醒并自查本标志，不再需要 shutdown。
extern volatile sig_atomic_t g_px_stop;

// ==================== M53-S2：HTTP 输出抽象（PxHttpOut） ====================
// 请求管道（px_http_dispatch / px_route_try_dispatch）只面向 PxHttpOut 写响应，
// 不直接触碰 fd/g_cur_conn —— 使 HTTP/1.1（TCP/TLS 文本头）与 HTTP/3（QUIC 流
// H3 HEADERS/DATA 帧）共用同一套 vhost/路由/限流/日志/静态/.px 管道。
//   respond：一次性完整响应（头 + body）；HEAD 由 head_only 控制不发 body
//   begin/write/end：流式（大文件 Range 分段 / gzip 直发 / H3 DATA 分帧）
//   impl：传输后端（HTTP/1.1 = PxConn*）
typedef void (*PxOutRespondFn)(PxHttpOut* o, int status, const char* ct,
                               const char* body, int body_len, int head_only,
                               int keep_alive, const char* extra_headers);
typedef void (*PxOutBeginFn)(PxHttpOut* o, int status, const char* ct,
                             long long body_len, int head_only, int keep_alive,
                             const char* extra_headers);
typedef int  (*PxOutWriteFn)(PxHttpOut* o, const void* buf, size_t n);
typedef void (*PxOutEndFn)(PxHttpOut* o);
struct PxHttpOut {
    void* impl;
    PxOutRespondFn respond;  // 一次性完整响应
    PxOutBeginFn begin;      // 流式：响应头（Content-Length: body_len）
    PxOutWriteFn write;      // 流式：body 片段
    PxOutEndFn end;          // 流式收尾（HTTP/1.1 no-op；H3 发 DATA FIN）
};
// HTTP/1.1 实现初始化（impl=PxConn*；明文/TLS 统一，行为与旧 px_px_send_ex 一致）
void px_http_out_init_conn(PxHttpOut* o, PxConn* c);
// M53-S3：HTTP/3 请求接入桥（runtime.c）——把 H3 req dict 补全为与 HTTP/1.1 等价
// （query 拆分+解码 / version="HTTP/3" / request_id / cookie / form / body gzip 解压）
// 后送入公共管道 px_http_dispatch。req 需含 method/path/headers/body/remote（sid 等可选）。
void px_http_dispatch_h3(PxHttpOut* pout, LXValue req, int client_keep_alive);

// ==================== M222：`px_serve` 请求体契约（body / body_tmp / body_size / body_spill） ==========
// ⚠️ 这是本运行时**唯一**一处「同一语义、两种存放」的 API，改这里必须连 docs/PUXIAN_CHEATSHEET
//    的事实 249 一起改。修前（≤ m220）的缺陷 321/322：
//      · Content-Length > 1MiB ⇒ 体落盘而 `req["body"]` 给**空串**（与"真的没有体"不可区分）
//        ⇒ 调用方按常规读 body 得到空体、上游按业务错回 400 —— **静默丢体**；
//      · 同函数的 chunked 通路另有一条同族静默丢体（拿 64KB **栈**缓冲当累积区，
//        且边界判据 `pend_len + n < 65536` 漏扣 `body_off` ⇒ 最多越界 body_off 字节的**栈写**）。
//    定稿语义（CL 与 chunked **同一条实现**）：
//      体内存   ⇒ `req["body"]` = 体（字符串），无 `body_tmp`，无 `body_size`
//      体落盘   ⇒ `req["body"]` = **null**，`req["body_tmp"]` = 路径，`req["body_size"]` = 字节数
//      无体     ⇒ `req["body"]` = ""（空串，长度 0）
//    为什么落盘给 null 而不是空串：**null 是响亮的** —— `len(null)` / `null + str` / `null[0]` /
//      `null * 2` / `contains(null,…)` 一律 R1002；空串则"一切照常" ⇒ 忘判 body_tmp 的代码
//      会**当场报错**而不是静默丢数据（M163/R1003 立的「响亮优于静默」同款）。
//    落盘开关：opts.body_spill（默认 1 = 落盘）；阈值 env PX_BODY_SPILL_THRESHOLD（默认 1 MiB）；
//      临时目录 env PX_BODY_TMP_DIR（默认 /tmp）。
//    已知重复（下一轮）：chunked 框架逻辑另有一份 `px_read_chunked_body`（供 http_serve，
//      它**不落盘**、上限 256MiB）—— 两份实现是同族风险，计划把「来源/去处」抽象下沉后合并。

// M53-S4：px_serve opts.http3 用 —— 以公共 HTTP 管道托管启动 H3（QUIC/UDP）listener。
// cert/key 为空串 → 运行时自签（测试）；返回 listener id | -1（runtime_h3.c 定义）。
int64_t px_h3_server_listen_pipe(int port, const char* cert, const char* key);

// ==================== M109：handler 响应头透传（拒绝名单 + CRLF 防护 + 预算） ====================
// 背景见 runtime.c 中 PX_HDR_DENY 的注释（qg-issue 36）。runtime.c 与 runtime_route.c 共用。
//   · 默认放行，仅拦 PX_HDR_DENY（runtime 自管 / 破坏报文完整性 / 逐跳头）；
//   · 键/值任一含 \r\n 一律丢弃（M57-S7 CRLF 防护完整保留，叠加而非替代）；
//   · 预算上限 PX_HDR_EXTRA_CAP（注意：px_out11_begin 的头缓冲须 ≥ 此值 + 状态行余量）。
#define PX_HDR_EXTRA_CAP 4096

// 把 headers dict 追加为 "K: V\r\n" 到 extra（起始偏移 off）；skip_ct=1 跳过 Content-Type。
// 返回追加后的新偏移；out_dropped（可 NULL）返回因预算丢弃的条数。丢弃均计入全局计数并可观测。
int px_hdr_append(LXValue hdrs, char* extra, int off, int extra_sz, int skip_ct, int* out_dropped);
// 是否在拒绝名单内（大小写不敏感）
int px_hdr_blocked(const char* k);

// ==================== M256（第 120 轮）：EINTR 族 —— IO 原语（一条语义、一份实现） ====================
// 病灶：并发 GC 的 stop-the-world 给**每个活跃线程**发 SIG_GC_STOP；线程若阻塞在系统调用上，
//   调用被**打断**并返回 -1/EINTR —— 而「被打断 != 失败」。
// ⚠️ SIG_GC_STOP 装了 SA_RESTART，但 signal(7) 有一张「**永不重启**」清单，两类正是热路径：
//   · 设了 SO_RCVTIMEO/SO_SNDTIMEO 的 socket 系统调用（本运行时用户面 fd **都设了**）；
//   · poll / select / epoll_wait / nanosleep / usleep / sigsuspend。
// 实现见 runtime.c 同名函数；静态守卫 selfhost/check_eintr.sh。
int px_io_poll(struct pollfd* fds, nfds_t n, int timeout_ms);
int px_io_epoll_wait(int epfd, struct epoll_event* evs, int maxev, int timeout_ms);
void px_io_sleep_ns(int64_t ns);       // 睡够 ns（被打断则续睡剩余）
void px_io_sleep_ms(int64_t ms);
void px_io_sleep_us(int64_t us);
ssize_t px_io_read(int fd, void* buf, size_t n);
ssize_t px_io_write(int fd, const void* buf, size_t n);
ssize_t px_io_recv(int fd, void* buf, size_t n, int flags);
ssize_t px_io_send(int fd, const void* buf, size_t n, int flags);
ssize_t px_io_recvfrom(int fd, void* buf, size_t n, int flags, struct sockaddr* sa, socklen_t* sl);
ssize_t px_io_sendto(int fd, const void* buf, size_t n, int flags, const struct sockaddr* sa, socklen_t sl);
int px_io_accept(int fd, struct sockaddr* sa, socklen_t* sl);
int px_io_connect(int fd, const struct sockaddr* sa, socklen_t sl);

#ifdef __cplusplus
}
#endif

#endif // PX_RUNTIME_H
// 调试辅助：对象是否仍注册在对象表（未回收）
int px_gc_contains(LXObject* o);

// ==================== M239（第 116 轮）：match 非穷尽 ⇒ R1003 ====================
// 三轨一条真相：全部 arm 都不匹配（含 guard 全假）⇒ **响亮报错**，绝不静默。
//   修前：解释轨 R1003（正确）；C/VM 轨**静默返回 subject 值**
//   （`let r = match 9: case 1: "one"` ⇒ r == 9）—— 静默错值，比报错危险得多。
// 消息 = "R1003: match 未匹配任何分支（非穷尽）：" + str(subject)，渲染器与 str()/print 同源（M233）。
// ⚠️ 不 px_root_push：subj 由调用方持有（VM 帧槽是根 / C 轨 C 局部走保守扫描），本函数不新建容器。
LXValue px_match_fail(LXValue subj);
// 元组模式的结构判据：tuple 或 list 且长度恰为 n（对齐解释轨 i_match_pattern 的 PatTuple 分支）。
int px_match_tuple(LXValue v, int n);

// ==================== M392（PX-025）：try/catch 的运行时帧栈 ====================
// 病灶：px_error 在 C 轨是「打印 + exit」⇒ 任何运行时错误都直接杀进程，用户代码无法兜。
//   本段提供**唯一的捕获机制**：px_error 在 g_try_top 非空时存消息 + longjmp 回最内层帧。
//
// ⚠️ 三条硬约束（写在这里是因为它们违反后不会编译报错，只会偶发段错误）：
//   ① setjmp 必须展开在**生成代码的帧内**（PX_TRY_BEGIN 是宏）—— 藏进普通函数再返回 = UB。
//   ② 帧是**栈上的 jmp_buf**：body 里 return/break 跳走前必须弹帧（cg_stmt 按 try_depth 发
//      px_try_pop）—— 否则 g_try_top 指向已退出的栈帧，之后任一 px_error 都会跳进去。
//   ③ longjmp 跳过 GC 的 px_root 登记 ⇒ push/pop 两侧各做一次
//      px_root_iso_mark_deep / px_root_restore_iso（与 px_native_call_capture 同范式）。
// ⚠️ 本段位于 `#endif // PX_RUNTIME_H` 之后（与 M239 段同处）⇒ 函数声明重复无碍，
//   但 **typedef 重复定义会报 conflicting types**（runtime_h3.c 会两次 include 本头）。
//   故 typedef 单独加一层 guard（M392 首跑实测：runtime 预编译缓存建立失败就是这个）。
#ifndef PX_TRYFRAME_DEFINED
#define PX_TRYFRAME_DEFINED
typedef struct PxTryFrame {
    jmp_buf jb;                  // 捕获点（栈上，随帧消亡）
    struct PxTryFrame* prev;     // 外层帧（NULL = 无外层）
} PxTryFrame;
#endif

void px_try_push(PxTryFrame* f);   // 压帧（GC 根水位本版不接，见 runtime.c 同段注释）
void px_try_pop(void);             // 弹帧 + 恢复 GC 根水位（空栈时是空操作）
const char* px_try_msg(void);      // 最近一次被捕获的错误文本（catch 的 e 取此值）
int  px_try_active(void);          // 是否处于某个 try 帧内

// 捕获点展开（宏，保证 setjmp 在调用者帧）：返回 0 = try 体入口，非 0 = 从 px_error 跳回。
#define PX_TRY_BEGIN(f) (px_try_push(&(f)), setjmp((f).jb))
