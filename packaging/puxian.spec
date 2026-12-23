# ============================================================
# packaging/puxian.spec —— PuXian RPM 打包定义（M73：dnf/yum 分发）
# ------------------------------------------------------------
# 用法（由 packaging/build_rpm.sh 驱动，勿手动裸跑 rpmbuild）：
#   rpmbuild -bb \
#     --define "_sourcedir <dir>" \
#     --define "pxtag m72"          # 里程碑（Release 字段）
#     --define "pxsha 2e6ac8d"      # commit short sha（仅日志/追溯用；M533 起不再进 Source 名）
#     packaging/puxian.spec
# 布局（对齐 tools/px argv0 自发现：软链 /usr/bin/px → 包根/tools/px，
#   /usr/bin/pxc → px（兼容别名，M86-S0），任意 cwd 可用，免 PX_STDLIB）：
#   /usr/share/puxian/     包树（tools bootstrap stdlib runtime LICENSE RELEASE.md ...）
#   /usr/bin/px  -> /usr/share/puxian/tools/px
#   /usr/bin/pxc -> px（同目录相对软链，等价别名）
# 依赖：仅 gcc（pxc build 需要 cc）。bootstrap/* 均 statically linked，
#   零动态库依赖，跨发行版通用（RHEL/Fedora/Rocky/Alma/openEuler/CentOS...）。
# 版本：主版本 %{pxver} 由 build_rpm.sh 自 git tag 派生并 --define 注入
#   （tag v<ver>[-m<里程碑>]，如 v0.2.0 / v0.1.0-m72 → pxver=0.2.0 / 0.1.0），
#   禁止写死 —— 版本升格只需打新 tag，spec 自动跟随。
#   Release=1.<里程碑>.el<dist>（无 -m 段时 build_rpm.sh 兜底 dev 或 m<最近里程碑>）
#   → RPM 版本序递增正确（1.m72 < 1.m73；0.2.0 < 0.2.1），dnf upgrade 自动升级。
# ============================================================

Name:           puxian
Version:        %{pxver}
Release:        1.%{pxtag}%{?dist}
Summary:        PuXian programming language compiler and toolchain
License:        Apache-2.0
URL:            https://github.com/NanzhanGroup/PuXian
# M274：tarball 名去冗余（版本第三段已含里程碑号）⇒ Source0/%setup 必须同步，
#   否则 rpmbuild 报 Source0 缺失。**Release 段刻意保留 %{pxtag}**（版本序载体，见文件头）。
# M533：主包 tarball 名 M532 起是 puxian-<ver>-linux-<arch>.tar.gz（统一命名）⇒
#   Source0/%setup 必须跟着走，否则 Release el7 job 红在
#   「error: File /root/rpmbuild/SOURCES/puxian-0.2.532-db47706.tar.gz: No such file」。
Source0:        puxian-%{version}-linux-%{_target_cpu}.tar.gz

# pxc build 需要 C 编译器（gcc 静态链接 .px → ELF）
Requires:       gcc
# px build 一律以 -static 链接产物 ⇒ 需要**静态 libc**（M168 补：历史只写 gcc，
#   用户装完 `px build` 就栽在 gcc 的 "cannot find -lc" 上）。
# 各发行版的归属（M168 实测）：el7/el9 → 包名 `glibc-static`（glibc-devel **不含** libc.a）；
#   openEuler → **没有 glibc-static 包**，libc.a 由 `glibc-devel` 随 gcc 到位。
# 静态 libc 的**依赖策略**（M168 实测定稿）：
#   ① el7（rpm 4.11）**不支持弱依赖**（Recommends 是 rpm 4.12 起）⇒ 不能写 Recommends；
#      也**不写硬依赖**：硬依赖会阻断安装（vault 源取不到 glibc-static 时
#      `yum install puxian` 直接失败 —— "装不上包"比"px build 缺静态 libc"严重得多），
#      且 el7 上 `px build` 本来就需 gcc ≥ 4.9（C11 stdatomic），单补 glibc-static 也不够。
#   ② el9 / openEuler：用 Recommends（dnf 默认装弱依赖；openEuler **没有** glibc-static
#      包名，libc.a 由 glibc-devel 随 gcc 到位 ⇒ 弱依赖缺失静默跳过，正是我们要的行为）。
#   ③ 两条路径下"缺件"都不是谜题：tools/px 有**静态 libc 预检**，直接给出补装命令。
%if "%{?dist}" != ".el7"
Recommends:     glibc-static
%endif
Requires:       bash
Requires:       tar

# bootstrap/* 静态 ELF，无需动态库；工具全为 bash + 自举二进制
AutoReqProv:    no

# 免 debuginfo/debugsource 子包噪音 + 关闭 brp-strip：发布物含跨架构静态库
# （runtime/mbedtls/lib-aarch64/*.a）与 not-stripped 自举二进制，x86 构建机
# strip 会误伤；且保持 rpm 内文件与发布 tarball 逐字节一致（sha256 可对账）
%define         debug_package %{nil}
%global         _build_id_links none
%global         __os_install_post %(echo '%{nil}')

%description
PuXian (普贤) is a self-hosted, AI-first programming language whose compiler
is written in itself. This package installs the complete toolchain:
  px build / run / fmt / lint / test / bench / doc / lsp / mcp / version
  （pxc 为兼容别名，等价可用）

All bootstrap binaries are statically linked (zero dynamic deps), and px
locates its package root via argv[0] resolution, so it works from any
directory without PX_STDLIB.

%prep
%setup -q -n puxian-%{version}-linux-%{_target_cpu}

%install
rm -rf %{buildroot}
# 包树平铺到 /usr/share/puxian（= 发布 tarball 内容，strip 顶层目录）
install -d %{buildroot}%{_datadir}/puxian
cp -a tools bootstrap stdlib runtime registry \
      LICENSE RELEASE.md VERSION \
      %{buildroot}%{_datadir}/puxian/
# 可执行位兜底（cp -a 已保留，防个别环境 umask）
find %{buildroot}%{_datadir}/puxian/bootstrap -type f -exec chmod +x {} \;
chmod +x %{buildroot}%{_datadir}/puxian/tools/px \
        %{buildroot}%{_datadir}/puxian/tools/pxc \
        %{buildroot}%{_datadir}/puxian/tools/*.sh \
        %{buildroot}%{_datadir}/puxian/tools/pxpkg \
        %{buildroot}%{_datadir}/puxian/tools/routegen 2>/dev/null || true
# PATH 软链（argv0 自发现解析真实位置 → 包根；px 官方名 + pxc 兼容别名 M86-S0）
install -d %{buildroot}%{_bindir}
ln -s %{_datadir}/puxian/tools/px %{buildroot}%{_bindir}/px
ln -s px %{buildroot}%{_bindir}/pxc

%files
%{_datadir}/puxian/
%{_bindir}/px
%{_bindir}/pxc

%changelog
* Mon Sep 07 2026 The PuXian Authors - 0.2.0
- 打包链版本宏化：spec Version 由 build_rpm.sh 按 git tag 注入 %{pxver}，适配语义版本 tag v0.2.0（修复 el7 RPM job 因 spec 固定 0.1.0 与 tag 不一致而失败）

* Sun Sep 06 2026 The PuXian Authors - 0.1.0-m72
- 首个 RPM 打包（M73：dnf/yum 分发），内容对齐发布 tarball v0.1.0-m72
