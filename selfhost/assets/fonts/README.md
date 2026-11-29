# selfhost/assets/fonts —— 门夹具字体（不是 runtime 资产）

本目录的字体**只被门使用**（`selfhost/check_m452_font.sh` 与 `examples/m452_font/`），
不参与 runtime 编译、不进内核产物、不进 rpm 的运行时依赖。

## DejaVuSans.ttf

```
来源    DejaVu Fonts 2.37（系统包 dejavu-sans-fonts，/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf）
大小    757076 字节
sha256  587010532e5204dc3015d8fb5ff4e04beb58cd211a3cdd1fe0dc47cefed0f942
许可    Bitstream Vera Fonts Copyright + Arev Fonts Copyright（自由使用/修改/再分发，
        须保留版权与许可声明；详见 https://dejavu-fonts.github.io/License.html）
用途    m452_font 判据体的 **FreeType 冻结量**锚（upem=2048 · ascent=1901 · desc=-483 ·
        @32px asc_px=30/desc_px=8 · "Hello"@32 前进量 82 · "A"@32 画布 22×38）
```

**为什么随仓带一份**：CI runner 上没有系统字体（也不能假定有），门要自包含；
判据里的冻结量是**针对这份字体**采集的 —— 换字体必须重算冻结量（门 C5 用 sha256 卡住这件事）。
