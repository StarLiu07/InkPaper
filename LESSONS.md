# LESSONS

## UI / Flutter

### 滚动容器内禁止使用 `LiquidGlassLayer` 系组件

- **错误**：在 `ListView` / `SingleChildScrollView` 等滚动容器里放 `GlassPanel` / `GlassPill` / `GlassLayerScope`（底层都是 `LiquidGlassLayer`）。玻璃层按捕获时的组原点绘制底面，滚动或 `Transform` 位移后与组件自身的盒模型错位；真机上的表现是卡片下半截留下深灰黑框（周期回顾统计卡），或胶囊底面被裁掉、只剩悬空文字（周期回顾「近7天 / 近30天」）。
- **两次踩坑**：AI 洞察视角手风琴（`46822ee`）；周期回顾页统计卡与周期切换胶囊。
- **替代**：滚动流里的卡片用 `PaperSurfaceCard`；胶囊 / 小控件用纯盒模型（`AnimatedContainer` / `DecoratedBox` + `Material` + `InkWell`）自绘半透纸底 + 发丝描边，不引用 `LiquidGlass`。真玻璃只留给不随滚动位移的悬浮层。
- **回归**：组件测试断言滚动 / 位移后 `find.byType(LiquidGlass)` 与 `find.byType(LiquidGlassLayer)` 均为 `findsNothing`，并校验底面 `getRect` 与胶囊一致。

### `LiquidGlass` 内部禁止叠 `InkSparkle` / 焦点态 / 拆分无圆角热区

- **错误**：在 `LiquidGlass` 里放默认配置的 `InkWell`（`canRequestFocus` 默认 true、`hoverColor` / `focusColor` 默认有值、`splashFactory` 走 M3 默认 `InkSparkle`）。片元着色器叠在玻璃自己的片元上，桌面端/模拟器的悬停、键盘焦点或按下高亮会留在玻璃表面不下去；真机表现为首页底部输入条「记点什么…」区域从 `+` 右缘硬切的一块深灰矩形黑框。
- **两次踩坑**：首页底部输入条把同一个 `_showAddNoteForm` 动作拆成 `+`（58dp）与文案（`Expanded`）两颗 `InkWell`，中间那颗没给 `borderRadius`，按下即出现接缝；看图 / 视频悬浮玻璃钮同样默认 `InkSparkle`。
- **规则**：玻璃内的 `InkWell` 一律显式写 `borderRadius`（与玻璃形状同值）+ `canRequestFocus: false` + `focusColor` / `hoverColor` 为 `Colors.transparent` + `splashFactory: NoSplash.splashFactory` + `splashColor: Colors.transparent`，只靠 `highlightColor`（≤ 0.10 alpha）表达按下；外层 `LiquidGlass` 必须显式给 `clipBehavior: Clip.antiAlias`，否则圆角外的 ink 会画成直角。同一目标动作用一颗 `InkWell` 覆盖整片热区，不要拆成相邻两颗去拼。
- **回归**：组件测试遍历玻璃内的 `InkWell`，断言上述五个属性与 `LiquidGlass.clipBehavior`。
