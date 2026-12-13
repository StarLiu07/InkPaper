# LESSONS

## UI / Flutter

### 滚动容器内禁止使用 `LiquidGlassLayer` 系组件

- **错误**：在 `ListView` / `SingleChildScrollView` 等滚动容器里放 `GlassPanel` / `GlassPill` / `GlassLayerScope`（底层都是 `LiquidGlassLayer`）。玻璃层按捕获时的组原点绘制底面，滚动或 `Transform` 位移后与组件自身的盒模型错位；真机上的表现是卡片下半截留下深灰黑框（周期回顾统计卡），或胶囊底面被裁掉、只剩悬空文字（周期回顾「近7天 / 近30天」）。
- **两次踩坑**：AI 洞察视角手风琴（`46822ee`）；周期回顾页统计卡与周期切换胶囊。
- **替代**：滚动流里的卡片用 `PaperSurfaceCard`；胶囊 / 小控件用纯盒模型（`AnimatedContainer` / `DecoratedBox` + `Material` + `InkWell`）自绘半透纸底 + 发丝描边，不引用 `LiquidGlass`。真玻璃只留给不随滚动位移的悬浮层。
- **回归**：组件测试断言滚动 / 位移后 `find.byType(LiquidGlass)` 与 `find.byType(LiquidGlassLayer)` 均为 `findsNothing`，并校验底面 `getRect` 与胶囊一致。
