# 贴纸系统重构（StickerSystem / .dieCut）Spec

日期：2026-11-26  
状态：待确认

## 1. 背景与目标

现有贴纸实现（[StickerView.swift](file:///Users/steve/project/有谱/youpu-mobilesam-1117/youpu-mobilesam/youpu/YouPu/Features/PhotoCapture/StickerView.swift)）采用 `blur + alphaThreshold` 拟合轮廓，存在三个根本问题：

1. **纸边过窄且不均匀**：白边缩到双列仅 3–4 pt，白碗/白盒等浅色食物容易融进背景；一加宽则细部（吸管、餐具柄、文字笔画）被模糊冲淡变细，粗细不一。
2. **边缘发软或发脏**：模糊阈值切出的轮廓缺少刀模般的清晰切口；四周均匀阴影在浅纸底上偏灰发脏，且容易在画布边缘被硬裁切。
3. **不支持多轮廓扩展**：所有绘制逻辑写死在 `StickerRing` 中，后续无法平滑扩展邮票齿孔、拍立得等不同外形。

本版目标：
- 建立三层解耦的贴纸渲染架构（**轮廓造型层 + 纸张材质层 + 落纸阴影层**），通过统一的风格参数驱动；
- 本期优先把 **`.dieCut`（轮廓模切贴纸）** 做到“宽而匀、圆而净、短底影、零裁切”的实体贴纸质感，同时覆盖**食物图片贴纸**与**食记菜名文字贴纸**；
- 为下一阶段的 **`.postage`（邮票齿孔）** 等异形轮廓预留清晰扩展位，不提前实现未启用代码；
- 不对历史已保存的旧贴纸 PNG 做强制数据迁移（旧数据继续兼容可读，新拍食记及实时文字贴纸生效）。

## 2. 什么是 `.dieCut`？

**Die-Cut（模切 / 异形刀模贴纸）** 是实体贴纸印刷术语，指沿着主体外形轮廓向外等距留出一圈圆润饱满的纸边，再用刀模沿外轮廓切出的贴纸形态（对应白底参考图风格）。

在代码设计上，`.dieCut` 是贴纸组件（`StickerView` / `StickerImageRenderer`）的一个**轮廓风格参数**（`StickerContourStyle.dieCut`），同时作为默认风格；未来新增邮票风时，只需扩展同一套风格参数（如 `.postage`），外层的纸张色阶、切边质感、落纸投影和画布留白体系全部复用。

## 3. 设计审美基准（对标白底模切风格）

1. **纸边厚度**：视觉纸边占显示宽度的 **3.2%**（双列 170 pt 宽下约 **5.4 pt**，详情 300 pt 大图下约 **9.6 pt**），对标白底模切参考图的利落精致比例；对超宽扁图按高宽比 `1.5` 限幅，避免扁平物体纸边过厚。
2. **处处等宽 + 外角圆润 + 小缝闭合**：
   - 无论主体是粗餐盘还是细吸管，外扩纸边厚度严格相等；
   - 所有锋利外角（尖角、笔画端头）自动外扩为平滑圆弧；
   - 通过轻度形态学闭运算，平滑主体边缘细小锯齿并适度桥接窄缝（如薯条锯齿、文字字间距），形成一整块可撕起的完整纸片；同时保留明显的大封闭孔洞（如甜甜圈/环形物体）。
3. **纸面净度与微切口**：
   - 贴纸纸面采用**极净暖白**（比 `QiShiColor.surfaceCanvas` 略净半度，无冷蓝偏色），在暖纸纹画布上呈现“新贴上的哑光厚纸”层次；
   - 外轮廓最外沿增加 **0.5 pt 级极淡暖灰切口边**（基于 `QiShiColor.borderSubtle`），确保白色餐具或纯白纸边在浅纸底上依然边界清脆、不糊成一片。
4. **短促偏正下的厚纸影（不脏）**：
   - 模拟顶光下 ~0.5 mm 厚卡纸贴纸的物理厚度影：顶部和左右几乎无发散灰雾，阴影集中在**正下方**，短促收紧、边缘干净；
   - 阴影色统一复用暖深褐 `QiShiColor.shadowPrimary`，绝不出现四周黑圈或截断硬线。

## 4. 三层解耦架构与接口设计

核心文件仍收口在贴纸模块（或沉淀到设计系统组件 `Core/DesignSystem/Components/QiShiSticker.swift` + 保留 `Features/PhotoCapture/StickerView.swift` 桥接，视接入范围定），职责分为三层：

```text
主体输入（CGImage / SwiftUI View）
  │
  ▼
[1. 轮廓层 StickerContourStyle]  ── 计算“纸片外轮廓距离场 / 遮罩”
  │   └─ .dieCut(DieCutOptions)      （本期实现：欧氏距离场精确等距模切）
  │   └─ .postage / .polaroid        （未来扩展预留，本期不实现）
  ▼
[2. 纸面层 StickerPaperStyle]    ── 填充纸面色 + 1px 精准抗锯齿 + 极细切口边
  ▼
[3. 阴影层 StickerShadowStyle]   ── 统一顶光短促底影 + 动态安全画布留白
```

### 4.1 风格类型定义

```swift
/// 贴纸轮廓造型（面向未来邮票、拍立得等异形扩展的统一入口）
enum StickerContourStyle: Equatable, Sendable {
    case dieCut(DieCutOptions = .default)
}

struct DieCutOptions: Equatable, Sendable {
    /// 纸边宽度相对参考宽度的比例（默认 0.052，双列 170pt 约 8.8pt）
    var borderFraction: CGFloat = 0.052
    /// 宽扁图限幅纵横比上限
    var maxAspectRatio: CGFloat = 1.5
    /// 形态学闭运算平滑半径（相对 borderWidth 的比例，用于熨平锯齿与文字窄缝）
    var smoothingRatio: CGFloat = 0.35
    /// 主体前景有效 alpha 阈值，过滤 Vision 边缘极弱半透明噪点
    var alphaThreshold: Float = 0.08
    /// 是否强制使用固定像素/pt 纸边宽度（供文字贴纸等按 pt 指定宽度的场景使用）
    var fixedBorderWidth: CGFloat? = nil

    static let `default` = DieCutOptions()
}

struct StickerPaperStyle: Equatable, Sendable {
    /// 纸面底色（极净暖白，与暖纸背景同色温且清亮干净）
    var surfaceColor: Color = Color(.sRGB, red: 1.000, green: 0.999, blue: 0.996, opacity: 1)
    /// 外沿极淡纸片切口线（压至极轻，避免顶部出现灰线）
    var rimColor: Color = QiShiColor.borderSubtle
    var rimOpacity: Double = 0.08
    /// 切口线占纸边宽度的比例（约合屏幕上 0.5pt）
    var rimWidthRatio: CGFloat = 0.06

    static let warmMatte = StickerPaperStyle()
}

struct StickerShadowStyle: Equatable, Sendable {
    /// 阴影整体强度倍率（文字贴纸叠加在食物图上时适度收轻）
    var intensity: Double = 1.0
    /// 近底辅助影（置 0 避免双色台阶，确保厚阴影主体单一均匀色调）
    var contactOpacity: Double = 0.0
    var contactRadiusRatio: CGFloat = 0.0
    var contactOffsetYRatio: CGFloat = 0.0
    /// 主厚底影（1.25× 纸边下偏移 + 0.26× 紧收外缘羽化，主体均匀、仅外沿柔和渐变，顶部零泄漏）
    var ambientOpacity: Double = 0.30
    var ambientRadiusRatio: CGFloat = 0.26
    var ambientOffsetYRatio: CGFloat = 1.25

    static let cardstock = StickerShadowStyle()
    static let subtleLabel = StickerShadowStyle(intensity: 0.85)
}

struct StickerAppearance: Equatable, Sendable {
    var contour: StickerContourStyle = .dieCut()
    var paper: StickerPaperStyle = .warmMatte
    var shadow: StickerShadowStyle = .cardstock

    static let foodDieCut = StickerAppearance()
    static let labelDieCut = StickerAppearance(
        contour: .dieCut(DieCutOptions(smoothingRatio: 0.55, fixedBorderWidth: 7)),
        paper: .warmMatte,
        shadow: .subtleLabel
    )
}
```

### 4.2 视图与渲染器调用方式

- **SwiftUI 视图**：`StickerView(size: ..., appearance: .foodDieCut) { ... }`（保留默认参数，现有调用点平滑兼容）。
- **离线图像烘焙**：`StickerImageRenderer.render(_ image: CGImage, appearance: StickerAppearance = .foodDieCut) throws -> CGImage`。

## 5. `.dieCut` 核心算法：精确欧氏距离场（Exact 2D EDT）

放弃 `blur + alphaThreshold`，改用精确的二维欧氏距离变换（Felzenszwalb & Huttenlocher 线性时间 $O(W \times H)$ 两遍 1D 抛物线包络算法，纯 Swift 零第三方依赖）：

### 5.1 处理管线

1. **提取二值掩码 $M$**：
   - 读取主体图的 Alpha 通道，将 `alpha >= alphaThreshold`（默认 `0.08`）标记为前景，自动过滤 Vision 边缘极弱半透明噪点（如 `alpha ≈ 0.02`）。
2. **形态学闭运算平滑（Closing）**：
   - 半径 $r_s = \text{borderWidth} \times \text{smoothingRatio}$；
   - 对 $M$ 的背景求欧氏距离，膨胀 $r_s$ 得 $M_1$；再对 $M_1$ 的前景求欧氏距离，腐蚀 $r_s$ 得 $M_{\text{smooth}}$；
   - 效果：自动填平锯齿毛刺、文字笔画间细小凹槽，同时保持外轮廓自然圆顺、不糊大孔洞。
3. **精确等距外扩 + 亚像素抗锯齿 + 微切口**：
   - 对 $M_{\text{smooth}}$ 的背景计算每个像素到前景的真实欧氏距离 $d$；
   - 抗锯齿过渡带宽 $w_{\text{aa}} = \max(1.2, \text{borderWidth} \times 0.03)$（约 1–1.5 px）；
   - 每个像素的纸片透明度：
     - $d \le \text{borderWidth}$：`alpha = 1.0`；
     - $\text{borderWidth} < d < \text{borderWidth} + w_{\text{aa}}$：按 `smoothstep` 平滑衰减至 `0`；
     - 其余：`alpha = 0`；
   - 在最外沿窄带 $\text{borderWidth} - w_{\text{rim}} \le d \le \text{borderWidth}$ 混入极淡的 `paper.rimColor`（`rimOpacity`），形成清脆的模切纸片侧边感。
4. **方向性厚纸阴影 + 主体合成**：
   - 在 CoreGraphics 上下文中先绘制两层偏正下方的暖褐阴影（`contact` + `ambient`），再叠加纸片轮廓层，最后在顶层绘制原始高清彩色主体图，确保主体色彩零衰减、零模糊。

### 5.2 性能控制

- 距离场计算在大图（如 `1536×2048`）上无需逐原像素运行：若画布长边超过 `1024 px`，在 **最大边 `1024 px`** 的单通道 `Float` 网格上计算 EDT（约 10–18 ms），随后双线性采样合成到目标分辨率；主体彩色照片本身仍以原始高清像素贴在最上层，**边缘平滑度和照片清晰度无损**。
- 文字贴纸画布仅约 `300×90 px`，EDT 耗时 **< 1 ms**，按 `(text, dynamicTypeSize, displayScale)` 缓存渲染结果，滚动列表零卡顿。

## 6. 画布留白与防裁切规则

为彻底根治“白边或阴影碰壁硬裁切”，画布留白不再硬写死 6%，而是与纸边宽度和阴影外扩联动：

- `StickerSubjectLayout` 的安全边距比例调整为 **`paddingFraction = 0.11`**（相对 `max(crop.width, crop.height)`）：
  - 以最紧凑的 `1:1` 方图（`crop = 1000×1000`）为例：`padding = 110 px`，`canvas = 1220×1220`；
  - `borderWidth = 1220 × 0.052 ≈ 63 px`；
  - 纸边外剩余透明边距：`110 - 63 = 47 px`；
  - 底部阴影最大视觉延伸：`offsetY + 2 × radius = 63 × (0.26 + 2 × 0.28) ≈ 51 px`（在 47 px 处 95% 以上已衰减至不可见，若将 `paddingFraction` 设为 **`0.12`** 则剩余 `56 px > 51 px`，四边 100% 透明 `alpha == 0`，绝对无裁切）。
- **结论**：`StickerSubjectLayout` 统一采用 **`paddingFraction = 0.13`**，预览（`StickerSubjectPreview`）、未装饰落位图（`renderSubject`）与成品贴纸（`StickerImageRenderer`）三者严格共用同一画布尺寸，落位过渡零跳变。
- 文字贴纸 `MealNameSticker` 接入 `fixedBorderWidth = 5.5 pt`，与双列食物贴纸视觉等宽。

## 7. 食记文字贴纸（`MealNameSticker`）同步升级

- 接入 `StickerAppearance.labelDieCut`（固定纸边宽度 `7 pt`、较高平滑度 `smoothingRatio = 0.55`、轻一档厚纸影 `subtleLabel`）；
- 汉字之间的尖锐凹槽通过闭运算自然桥接成圆润饱满的整体白底（对标参考图中的 `drew house` 文字贴纸），不再出现紧贴笔画的疙瘩轮廓；
- 保留现有的随机微倾角度（`±5°`）和无障碍语义合并。

## 8. 未来多轮廓扩展预留（本版不实现）

未来接入邮票（图 2）或拍立得时：
1. 在 `StickerContourStyle` 新增 `.postage(PostageOptions)` / `.polaroid(PolaroidOptions)`；
2. 仅新增对应的**轮廓路径/遮罩生成器**（例如 `.postage` 生成圆角矩形 + 四周等距半圆齿孔路径，内嵌裁剪照片，纸面换用奶油黄特种纸 `StickerPaperStyle`）；
3. 阴影层（`StickerShadowStyle`）、渲染管线（`StickerImageRenderer`）、SwiftUI 容器（`StickerView`）与存储层全部复用，业务页面（食记瀑布流/自由画布）零侵入。

## 9. 验收标准

### 单元测试（`YouPuTests`）
1. **等宽与圆角**：同一画布上同时包含粗块（宽 100px）与细条（宽 6px，模拟吸管）时，两处外扩纸边厚度误差 `<= 1.5 px`；直角顶点外扩后呈平滑圆弧。
2. **闭运算与大孔洞**：细小凹槽被平滑填合；`128×128` 含 `48×48` 封闭空洞时中心仍保持透明（`alpha < 10`）。
3. **去噪与完整外缘**：极弱前景噪点（`alpha = 0.02`）不被放大成白块；主体贴近源图边缘时，生成贴纸的四条最外边缘像素均保持 `alpha == 0`（零阴影裁切）。
4. **落位一致性**：`LocalRecipeImageStore.renderSubject` 与 `VisionStickerStore.save` 输出尺寸严格一致；更新 `stickerPreviewUsesSavedCanvasGeometry` 适配新的 `0.12` 留白系数。
5. **多比例归一化**：竖图与方图在等宽双列下纸边视觉宽度一致，超宽扁图按 `1.5` 限幅。

### 实机视觉验收
1. 拍摄白瓷碗、白外卖盒等浅色物体时，贴纸拥有 8–9 pt 厚实饱满的暖白纸边，外轮廓圆润清脆，与暖纸纹背景边界分明。
2. 拍摄带细长吸管/餐具的物体时，吸管与杯身纸边一样厚实均匀，无变细或断边。
3. 贴纸四周顶部/两侧干净无脏雾，底部呈现短促利落的厚纸影，无任何直线裁切痕迹。
4. 食记菜名文字贴纸饱满圆润，与食物图片贴纸风格统一，叠在食物底部时不发黑发脏。
