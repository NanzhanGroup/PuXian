/* ============================================================
 * W25 探针 C：Windows 侧是否真的有 ngtcp2 静态库（负控 / 能力证明）
 * ------------------------------------------------------------
 * 目的：证明 Windows target 上 `--no-quic` **不是配置偏好，是能力缺失**。
 *   如果 mingw 能链上 ngtcp2，这个程序会编译成功 → 那么「裁剪 QUIC」就该被质疑；
 *   如果链接报 undefined reference，说明 Windows 侧没有可链接的 ngtcp2
 *   （仓库 third_party/ngtcp2 只有头文件 + Linux/ac 版 .a）。
 * 期望：链接失败，错误里出现 ngtcp2_conn_new 或 ngtcp2_conn_client_new。
 * ============================================================ */
#include <ngtcp2/ngtcp2.h>

int main(void) {
    ngtcp2_conn *c = 0;
    /* 只取符号地址，不真正调用 —— 目的是让链接器必须解析它。
     * 注：本仓库 vendored ngtcp2 走「versioned」API（`ngtcp2_conn_client_new_versioned`），
     *     没有裸 `ngtcp2_conn_client_new`（第一版探针写成后者，得到的是**编译期**未声明，
     *     而不是**链接期**缺符号 —— 那就证明不了「Windows 侧没有可链接的 ngtcp2」）。 */
    void *p = (void *)&ngtcp2_conn_client_new_versioned;
    (void)p;
    return c != 0;
}
