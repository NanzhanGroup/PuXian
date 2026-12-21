# msquic 2.6.5（OpenSSL flavor）· Windows QUIC 后端（M530 S2）

来源：NuGet `Microsoft.Native.Quic.MsQuic.OpenSSL` 2.6.5（2026-12-20 取，原件见 /data/autodrive/m527-probe/）
许可证：msquic = MIT；OpenSSL flavor 另带 OpenSSL = Apache 2.0（同包 THIRD-PARTY-NOTICES）。
分发：只带 `dll/msquic.dll` 单件（4,196,136 B · md5 a28bd86fcea1912984b925cb05392a28 · OpenSSL 静态编入）。
不带 Schannel flavor（Win10 19045 无 TLS 1.3）。
编译口径（mingw-gcc）：-DQUIC_API_ENABLE_PREVIEW_FEATURES -include sal_compat.h -Wno-incompatible-pointer-types
  lib/msquic.lib + -lws2_32
见 docs/QUIC_WINDOWS_MSQUIC_PLAN.md。
