# 有谱 · 入谱等待态现代趣味釉下彩盘提示词规范 v2.1（非半满极简 · 亮白瓷水彩细节版）

> **核心母本定位**：深度提炼两张核心参考图（**蓝泡群鱼白瓷盘** + **左弯蓝泡珊瑚金鱼白瓷盘**）的艺术灵魂——**极净亮白瓷底 × 鲜活透明水彩/气泡釉 × 细腻手工点彩与飞沫细节 × 彻底打破「50:50 半满切饼」的自由极简构图**。
> **核心禁忌**：**不要半满分割（NO 50:50 half-full split）**、不要莫兰迪发灰发粉、不要发黄粗陶、不要 3D 实物投影、不要刺眼白窗反光。
> **用途**：供菜谱库「正在整理」实时状态卡（**1 + N 双层架构：底层静止素盘 × 顶层透明花纹 30fps Metal 墨晕**）、失败态空素盘、整理完毕后的「待掌勺」静态空盘及食记无图占位使用。

---

## 零、素盘底图生成提示词（1 + N 器型母版 · 先画素盘，再叠花纹）

> **生产工作流定位**：在「器型素盘 × 透明花纹」双层架构下，**先定器型、先出素盘**。每种器型（正圆盘、波浪花边盘、海棠盘、手捏椭圆盘、树叶盘等）只需生成 **1 张高质量纯白素瓷盘**作为底层母版（`Layer 1`），后续所有同器型的盘心花纹（`Layer 2`）都以这张素盘为画布基准对齐叠加，即可在整理中实现真实白瓷上的有机墨晕显色，失败态直接零开销展示真实素盘。

### 1. 素盘母版硬性规范
- **绝对正俯视**：100% 垂直 90° 正俯视平面视角（零倾斜、零透视变形），盘体几何中心严格居中。
- **素净无纹**：盘心与盘沿 **100% 纯白素釉**，严禁任何花纹、斑点、金边、文字、Logo、水渍或裂纹。
- **真实陶瓷器物感**：温润洁净的暖亮白瓷（`#FAF8F5`–`#FDFEFE`），带柔和微翘的圆润盘沿、极克制的浅盘内凹弧面过渡阴影（让用户一眼看出是真实有厚度的瓷盘，而非扁平白色圆片）。
- **光影纪律**：均匀柔和的顶漫射自然光，釉面温润微柔光，**严禁刺眼白色窗户反光、严禁高光耀斑、严禁桌面背景、严禁盘底外投影、严禁自带白色贴纸描边**（贴纸白边与阴影统一由客户端 `StickerView` 生成）。
- **画布输出**：1:1 正方形透明背景 PNG（推荐 `1024×1024` 或 `1254×1254` RGBA），盘体边缘紧贴画布安全边（与客户端 `StickerStyle.paddingFraction` 内缩逻辑配合；同器型的透明花纹与成品盘须保持完全一致的画布比例）。

---

### 2. 标准器型 A：极简正圆素白瓷盘（对应已上线 `RecipeOrganizingPlateVesselRound`）

#### English Prompt（直接复制）
```text
A single authentic handmade shallow round pure-white ceramic dinner plate with a smooth circular silhouette, subtly raised rounded upturned rim lip, and delicate soft inner-well concave depth — clearly a real thick glazed porcelain dish, NOT a flat paper circle or coaster. Shown in a strict 100% perpendicular 90-degree top-down flat-lay orthographic view, perfectly centered.

Surface & Glaze: Completely blank, unadorned warm-bright pure white porcelain (#FAF8F5 to #FDFEFE) with a soft, clean satin-gloss ceramic glaze and ultra-subtle natural rim-to-basin shading that reveals the gentle shallow curvature of the dish. Strictly NO patterns, NO motifs, NO speckles, NO gold trim, NO cracks, NO text, NO watermark.

Lighting & Isolation: Perfectly even, soft diffused museum overhead daylight with gentle smooth ceramic tonal transitions — strictly NO harsh white window reflections, NO sharp specular glare hotspots, NO table, NO hands, NO cast drop shadow outside the plate rim, NO white sticker outline.

Format: 1:1 square canvas, isolated on a completely transparent background (PNG with alpha channel), plate centered and filling ~96% of the canvas width so the rim sits cleanly near the edges.
```

#### 中文提示词（适用于即梦 / 可灵 / Nano Banana 等）
```text
一只真实有厚度的现代手作浅弧正圆纯白瓷餐盘，流畅简洁的正圆形轮廓，盘沿微微上翘圆润收口，盘内壁带极克制柔和的浅盘内凹立体过渡（一眼能看出是真实釉面瓷盘，绝不是扁平白圆片）。100% 严格垂直正俯视平面视角（零倾斜、零透视变形），严格居中。

材质与釉面：全盘 100% 素净无纹的温润亮白瓷（#FAF8F5 至 #FDFEFE），细腻柔和的薄瓷釉微光与自然的内壁浅灰柔影，衬托出温润的陶瓷厚度与凹陷感。绝对不要任何花纹、不要斑点、不要金边、不要开片裂纹、不要文字水印。

光影与抠图：均匀柔和的顶漫射自然光，绝对不要刺眼的白色窗户反光、不要尖锐高光耀斑、不要桌面、不要人手、不要盘体外侧投影、不要自带白色贴纸边框。1:1 正方形画布，盘体居中占满画面约 96%，纯透明背景 PNG（如不支持透明底则使用纯平中性深灰 #3D3D3D 无影背景）。
```

---

### 3. 万能多器型素盘填空模板（支持花边盘 / 海棠盘 / 椭圆盘 / 树叶盘等）

> **用法**：只替换下方 `【器型描述】`，即可批量生成光影、白瓷色温、正俯视规范 100% 统一的系列素盘母版：
> - **波浪花边圆盘**：`柔和的 14 瓣圆润波浪花边浅瓷盘` / `a gentle organic wavy scalloped round rim (about 14 soft rounded petal undulations)`
> - **海棠花形盘**：`优雅的四瓣圆润海棠花形浅瓷盘` / `a graceful four-lobed begonia flower silhouette with soft rounded corners`
> - **手捏微不规则椭圆盘**：`温润微不规则的手捏浅椭圆白瓷盘` / `a softly organic handmade slightly irregular oval ceramic dish`
> - **树叶形浅盘**：`极简流畅的宽叶形浅弧白瓷盘（无尖刺叶脉浮雕）` / `a minimalist smooth wide leaf-shaped shallow porcelain dish with clean soft contours and no carved veins`

#### 中文万能素盘模板
```text
一只真实有厚度的现代手作浅弧纯白瓷餐盘，器型为【在此填写器型描述，例如：优雅的四瓣圆润海棠花形浅瓷盘】，盘沿微微上翘圆润收口，盘内壁带极克制柔和的浅盘内凹立体过渡（真实釉面陶瓷器物感，绝不是扁平纸片）。100% 严格垂直正俯视平面视角（零倾斜、零透视变形），严格居中。

材质与釉面：全盘 100% 素净无纹的温润亮白瓷（#FAF8F5 至 #FDFEFE），细腻柔和的薄瓷釉微光与自然内壁柔影。绝对不要任何花纹、不要斑点、不要金边、不要裂纹、不要浮雕装饰、不要文字水印。

光影与抠图：均匀柔和的顶漫射自然光，绝对不要刺眼的白色窗户反光、不要尖锐高光耀斑、不要桌面、不要人手、不要盘体外侧投影、不要自带白色贴纸边框。1:1 正方形画布，盘体居中占满画面约 96%，纯透明背景 PNG（如不支持透明底则使用纯平中性深灰 #3D3D3D 无影背景）。
```

#### English Universal Blank-Vessel Template
```text
A single authentic handmade shallow pure-white ceramic dish shaped as [INSERT VESSEL SHAPE, e.g., a graceful four-lobed begonia flower silhouette with soft rounded corners], featuring a subtly raised rounded upturned rim lip and delicate soft inner-well concave depth — clearly a real thick glazed porcelain dish, NOT a flat paper cutout. Shown in a strict 100% perpendicular 90-degree top-down flat-lay orthographic view, perfectly centered.

Surface & Glaze: Completely blank, unadorned warm-bright pure white porcelain (#FAF8F5 to #FDFEFE) with a soft, clean satin-gloss ceramic glaze and ultra-subtle natural rim-to-basin shading that reveals the gentle shallow curvature of the dish. Strictly NO patterns, NO motifs, NO speckles, NO gold trim, NO embossed reliefs, NO cracks, NO text, NO watermark.

Lighting & Isolation: Perfectly even, soft diffused museum overhead daylight with gentle smooth ceramic tonal transitions — strictly NO harsh white window reflections, NO sharp specular glare hotspots, NO table, NO hands, NO cast drop shadow outside the rim, NO white sticker outline.

Format: 1:1 square canvas, isolated on a completely transparent background (PNG with alpha channel), dish centered and filling ~96% of the canvas width so the rim sits cleanly near the edges.
```

---

## 一、两张参考图深度解析（风格细节 · 绘画技巧 · 配色 · 非半满构图）

### 1. 艺术风格与微细节（让盘子像孤品手作、而非 AI 贴图的秘密）
* **瓷底与器形**：
  * **极净亮白瓷（Crisp Pure White Porcelain `#FDFEFE`）**，通透明亮，不是发黄发灰的奶油粗陶；
  * **100% 严格正俯视**，**14 瓣柔和圆润波浪花边浅瓷盘**（带微翘圆润盘沿与极克制的浅盘内凹感，绝非扁平纸杯垫）。
* **最迷人的 3 处手工微细节**：
  1. **透明水彩叠笔色阶**（图 2 珊瑚金鱼）：不是死板平涂，而是像真水彩一笔笔叠出的清透浓淡变化（鱼身淡粉橘 → 尾鳍明快珊瑚红）；
  2. **极克制的点彩与俏皮细节**（图 1 鱼身斑点 & 白环圆眼 / 图 2 鱼背细红点）：元素极少，但用极小巧的点彩赋予主体灵动俏皮的生命力；
  3. **边缘微飞沫/水晕呼应**（图 2 蓝泡旁飘进白瓷的极细微蓝点）：仿佛颜料自然呼吸进白瓷里，把色块与大片留白柔和串联。

### 2. 绘画技巧
* **环境肌理**：清透湿画水彩釉下晕染（Wet-on-Wet Luminous Watercolor Wash）或透明手工气泡釉（Translucent Bubble Glaze），水色清澈见底、边缘自然收住并带轻微颜料积色；
* **主角画法**：高明度、鲜活明快的现代极简手绘釉下彩，无黑色粗描边；所有图案 **100% 平绘封在清透薄瓷釉之下**，零 3D 浮雕与投影；
* **光影纪律**：均匀柔和的顶漫射自然光，薄釉清透显色，**严禁刺眼白色窗框反光**。

### 3. 配色方案（严格 2–3 色，其中 1 色做清澈渐变）
* **洁净亮白瓷底 `#FDFEFE`**：作为大面积呼吸舞台；
* **主色（1 色做高明度透明渐变）**：如清澈天蓝→钴蓝（`#BFE6FA → #3B8FD4`）、鲜活初夏嫩绿→青草绿（`#B9E37C → #4B9B4E`）、清透冰蓝→暮光靛蓝（`#A8C8EB → #2B4E96`）；
* **点睛色（高对比暖色，仅占 8%–18%）**：鲜活珊瑚橘红（`#F25C36`）、明快暖姜黄（`#F0BA32`）或温润深胡桃棕（`#5C4334`），**绝不掺灰发闷**。

### 4. 核心：打破「半满」的 3 种极简场景构图与元素对应关系
> **为什么坚决不要「半满（50:50）」？** 一半涂色、一半留白容易像机械切饼，显得呆板重复。真正高级的现代陶瓷构图采用以下 **3 种自由比例**：

1. **「偏边轻弯 + 70% 大留白」（源自图 2 · 约 25:75）**
   * 环境水釉/草影/云气只轻盈附在盘子一侧边缘约 **20%–30%**，把 **70%+** 的开阔纯白瓷留给舒展的主角（如长尾金鱼、漫步小牛、仰望小女孩），并在交界处飘出几粒极细的水色飞沫点，形成极致的「轻与重、密与疏」呼吸对望。
2. **「斜贯流动带 + 双侧呼吸」（源自图 1 · 飘带式构图）**
   * 一条宽窄自然变化的透明水彩带（如斜穿盘心的浅蓝溪流、一缕轻盈靛蓝星河、一片斜飘的云带）从盘子一角流向对角，**两侧都留出干净白瓷**；主角顺着流动带的边缘游弋或停驻，动感极强。
3. **「自由水晕小岛」（不切盘面 · 无地平线）**
   * 整个白瓷盘浑然一体，只在局部偏心位置用透明水彩自然晕开一小片不规则水塘/青坡/星云（四周不碰死盘边），主角围绕这片自由色晕形成轻松对话。
* **产品安全区保留**：无论哪种构图，**盘心区域均有色彩或主角经过**（保证墨晕 `0% → 25%` 立刻显色），且 **右下 4–5 点钟盘沿保持干净留白**给弧形「待掌勺」贴纸。

---

## 二、首只试验盘提示词（先做这 1 只验证「非半满 + 亮白瓷水彩细节」）

### 首选试验盘：`plate_tide_fish_starfish` —「轻潮游鱼 · 孤星」（潮汐 + 鱼 + 海星 · 非半满 28:72 亮白瓷水彩版）

> **非半满构图与元素对应**：彻底打破 50:50 半盘切饼！左侧仅约 **28%–32%** 沿花边轻弯铺开一片清澈天蓝→钴蓝渐变潮汐水釉（微探近盘心，边缘飘出几粒极细微蓝色水釉飞沫点），右侧留出 **~70% 极净亮白瓷大空间**；右侧偏上 **1 条舒展飘逸的鲜亮珊瑚橘红水彩鱼**（透明叠笔色阶 + 细点斑纹）顺着圆盘右弧微弯游向左侧潮汐；左下偏中潮水边缘处平绘 **1 颗小巧明快橘红带白点小海星**（100% 釉下平绘、零立体投影），把冷蓝潮汐与暖橘游鱼自然缝合；右下 4–5 点钟盘沿完全留白给「待掌勺」。

#### English Prompt（推荐直接复制）
```text
A single authentic handmade shallow pure-white porcelain dinner plate with a gentle, organic wavy scalloped rim (about 14 soft rounded petal undulations), subtly raised upturned rim lip, and delicate soft inner-well depth — clearly a real porcelain dish, NOT a flat paper coaster. Shown in a strict 100% perpendicular 90-degree top-down flat-lay orthographic view, centered with generous margin.

Fresh, bright, luminous watercolor underglaze ceramic art on crisp pure white porcelain (#FDFEFE) — strictly 3 clear joyful colors (NO half-and-half 50:50 split, NO dusty Morandi tones, NO chalky pastel, NO yellowish clay):
- Non-half-split asymmetric composition (~28% edge-hugging tide vs. ~72% airy pure white porcelain): Hugging only the left scalloped edge is a graceful, narrow crescent wash of clear receding ocean tide (~28%–32% of plate width) whose soft organic inner edge reaches gently toward the center of the plate, leaving ~70% crisp, luminous pure white porcelain completely open across the right side.
- Luminous blue tide: Fresh, clear wet-on-wet translucent sky-blue to vibrant cobalt-blue watercolor & delicate light bubble-glaze wash (#B8E4FA to #3888D0), showing crisp watery translucency, soft pigment pooling along the tide edge, and a few whisper-tiny blue watercolor splatter dots drifting gently into the open white porcelain.
- Fish & Starfish (graceful spatial dialogue, 100% FLAT underglaze painting):
  1. Swimming gracefully across the open upper-right pure white porcelain is ONE expressive, flowing hand-painted coral-orange goldfish (#F25C36) painted in luminous layered translucent watercolor (lighter peach-coral body transitioning to vivid tangerine-red flowing fins, accented with delicate tiny red-brown dots), curving naturally along the upper-right rim as it swims toward the blue tide near the center.
  2. Resting quietly near the lower-left wet edge of the blue tide (around 7 to 8 o'clock, well away from the rim) is ONE small, charming flat-painted bright tangerine-orange starfish dotted with crisp tiny white specks — seamlessly bridging the cool blue tide and the warm graceful fish.
- Strictly minimalist: ONLY the left-edge blue tide, ONE coral-orange fish, and ONE small starfish. Leave the lower-right rim area (4 to 5 o'clock) completely clean pure white porcelain. Strictly NO extra fish, NO shells, NO seaweed, NO clutter.

Technique & Lighting: Contemporary artisanal glazed white porcelain studio aesthetic — luminous transparent layered watercolor underglaze, delicate hand-painted dot details, NO black cartoon outlines. CRITICAL: both the fish and the starfish are painted 100% FLAT sealed beneath a clear porcelain glaze — strictly NO 3D relief, NO sculpted objects sitting on the plate, NO cast shadows underneath the starfish or fish. Perfectly even, soft diffused museum overhead daylight so colors stay bright, clear, and vibrant — strictly NO harsh white window reflections, NO specular glare hotspots, NO text, NO watermark, NO hands, NO table, NO cast drop shadow, NO white sticker outline.
Format: 1:1 square canvas, plate diameter ~82% of canvas width, isolated on a completely transparent background (PNG with alpha channel).
```

#### 中文提示词（适用于即梦 / 可灵等中文模型）
```text
一只真实有厚度的现代手作浅弧纯白瓷餐盘，柔和的 14 瓣圆润波浪花边，盘沿微微上翘收口并带克制的浅盘内凹立体感（绝不是扁平纸杯垫）。100% 严格垂直正俯视平面视角（零倾斜、零透视），完整居中。

晴朗清透的现代水彩釉下彩白瓷风格（极净亮白瓷底 #FDFEFE + 严格 3 个清澈明快的纯正色彩；绝对不要 50:50 半满分割、不要发灰发粉的莫兰迪色、不要发黄粗陶感）：
- 非半满「偏边轻弯 28:72」极简构图：不要把盘子涂成一半一半，左侧仅沿花边轻弯铺开约 28%–32% 宽度的清透浅蓝至钴蓝渐变潮汐水釉（融合湿画水彩与细腻透明气泡釉肌理，柔和有机水缘微微探近盘子中心，边缘飘出几粒极细微的蓝色水釉飞沫点进入白瓷），右侧留出约 70% 开阔通透的纯白瓷大留白。
- 游鱼与海星（优雅呼应，100% 釉下平绘）：
  1. 在右侧开阔纯白瓷偏上方，画 1 条舒展飘逸的鲜亮珊瑚橘红（#F25C36）手绘水彩金鱼，采用透明水彩叠笔色阶（鱼身淡粉橘过渡至尾鳍鲜活橘红，鱼背点缀极细巧的暖红小圆点），顺着右盘沿弧度优雅微弯游向盘心附近的蓝色潮汐；
  2. 在左下偏中靠近蓝色潮汐水缘处（约 7 到 8 点钟，远离盘边），平涂手绘 1 颗小巧明快的亮橘红色带小白点小海星，将左侧冷蓝潮汐与右侧暖橘游鱼自然缝合成轻盈平衡的三角呼应。
- 极度克制：全盘只有左侧轻弯蓝潮汐、1 条珊瑚游鱼与 1 颗小海星，不要多余小鱼、贝壳或水草；右下角 4 到 5 点钟盘沿保持完全干净的亮白瓷留白。

绘画技法与光影：当代独立陶艺工作室美学，清透湿画水彩叠染与细腻点彩釉下彩，无黑色粗描边；极重要：鱼与海星均 100% 平绘封在清透薄瓷釉之下，绝对不要立体浮雕感、不要实物摆放感、海星与鱼下方绝无任何投影。均匀柔和的顶漫射自然光，薄釉清透让色彩鲜亮干净，绝对不要刺眼的白色窗户反光、不要高光耀斑、不要桌面、不要人手、不要盘底阴影、不要文字水印、不要自带白色贴纸边框。1:1 正方形构图，盘子占画面约 82%，纯透明背景 PNG（如不支持透明底则改为纯平中性深灰 #3D3D3D 无影背景）。
```

---

## 三、v2.1 万能填空提示词模板（非半满极简 · 只需填写景物）

> **用法**：复制中文或英文模板，填入 `【场景与景物】` 和 `【非半满构图方式】`（3 选 1：`偏边轻弯 25:75` / `斜贯流动带` / `局部自由水晕`），即可批量产出风格 100% 统一、绝不呆板的原创现代白瓷盘。

### 1. 中文万能填空版（v2.1 非半满亮白瓷水彩）
```text
一只真实有厚度的现代手作浅弧纯白瓷餐盘，柔和的 14 瓣圆润波浪花边，盘沿微微上翘收口并带克制的浅盘内凹立体感（绝不是扁平纸杯垫）。100% 严格垂直正俯视平面视角（零倾斜、零透视），完整居中。

晴朗清透的现代水彩釉下彩白瓷风格（极净亮白瓷底 #FDFEFE + 严格 2 到 3 个清澈明快的纯正色彩，其中 1 种主色做透明水彩渐变；绝对不要 50:50 半满分割、不要发灰发粉的莫兰迪色、不要发黄旧陶感）：
- 场景与景物内容：【在此填写你的景物，例如：一弯轻盈清透的浅蓝气泡釉潮汐 + 1 枚亮珊瑚粉海螺 + 1 颗明快橘红小海星】
- 非半满极简构图与元素对应：【三选一保留一项：A. 偏边轻弯构图（环境水釉仅轻附盘沿一侧约 25%–30%，留出 70%+ 开阔亮白瓷给主角自由舒展） / B. 斜贯流动带构图（一条宽窄有变的透明水彩带斜穿盘心，两侧均保留亮白瓷呼吸留白） / C. 自由水晕小岛（局部偏心晕开一小片透明水彩，四周不碰死盘边）】
  1. 主角造型简洁现代、带透明水彩叠笔色阶与俏皮细节点彩（比例适中，缩小到 136pt 依然清晰），与环境色块边缘自然呼应，并在交界处飘出几粒极细微的水釉飞沫点；
  2. 盘心附近需有色彩或主角局部经过（便于中心晕染显色），右下角 4 到 5 点钟盘沿保持完全干净的亮白瓷留白；
  3. 极简克制：只画指定景物，绝不堆砌多余杂物。

绘画技法与光影：当代独立陶艺工作室美学，清透湿画水彩与透明气泡釉下彩，无黑色粗描边；所有景物 100% 平绘封在清透薄瓷釉之下，绝无立体浮雕感、绝无实物摆放感、绝无景物投影。均匀柔和的顶漫射自然光，薄釉清透使色彩鲜亮纯净，绝对不要刺眼的白色窗户反光、不要高光耀斑、不要桌面、不要人手、不要盘底阴影、不要文字水印、不要自带白色贴纸边框。1:1 正方形构图，盘子占画面约 82%，纯透明背景 PNG（如不支持透明底则改为纯平中性深灰 #3D3D3D 无影背景）。
```

### 2. English Fill-in-the-Blank Template（v2.1 Non-Half-Split Bright Porcelain Watercolor）
```text
A single authentic handmade shallow pure-white porcelain dinner plate with a gentle, organic wavy scalloped rim (about 14 soft rounded petal undulations), subtly raised upturned rim lip, and delicate soft inner-well depth — clearly a real porcelain dish, NOT a flat paper coaster. Shown in a strict 100% perpendicular 90-degree top-down flat-lay orthographic view, centered with generous margin.

Fresh, bright, luminous watercolor underglaze ceramic art on crisp pure white porcelain (#FDFEFE) — strictly 2 to 3 clear joyful colors with one translucent watercolor gradient (strictly NO 50:50 half-full split, NO dusty Morandi tones, NO chalky pastel, NO yellowish clay):
- Scene & motifs: [INSERT YOUR MOTIFS HERE, e.g., a narrow crescent of translucent sky-to-cobalt blue bubble glaze + 1 graceful coral-orange watercolor goldfish + delicate tiny blue glaze splatter specks]
- Non-half-split minimalist composition: [CHOOSE ONE: A. Asymmetric edge-hugging crescent (~25%–30% translucent glaze accent hugging one rim, leaving ~70%+ open pure white porcelain for the protagonist to breathe) / B. Sweeping diagonal watercolor ribbon flowing organically across the center with crisp white porcelain breathing space on both sides / C. Freeform off-center watercolor wash island surrounded by open pure white porcelain]
  1. Render the motifs in a clean, modern, lightly playful painterly style with translucent layered watercolor shading and tiny charming dot details, sized clearly for 136pt mobile thumbnails, interacting naturally with the glaze edge with a few whisper-tiny watercolor splatter dots drifting into the white porcelain.
  2. Ensure color or motif gently touches near the center of the plate, while keeping the lower-right rim area (4 to 5 o'clock) completely clean pure white porcelain.
  3. Strictly minimalist — include ONLY the specified motifs, NO extra clutter.

Technique & Lighting: Contemporary artisanal glazed white porcelain studio aesthetic — luminous transparent wet-on-wet watercolor / bubble glaze underglaze brushwork, NO black cartoon outlines. CRITICAL: all motifs are painted 100% FLAT sealed beneath a clear porcelain glaze — strictly NO 3D relief, NO sculpted objects, NO cast shadows underneath painted motifs. Perfectly even, soft diffused museum overhead daylight so colors stay bright, clear, and vibrant — strictly NO harsh white window reflections, NO specular glare hotspots, NO text, NO watermark, NO hands, NO table, NO cast drop shadow, NO white sticker outline.
Format: 1:1 square canvas, plate diameter ~82% of canvas width, isolated on a completely transparent background (PNG with alpha channel).
```

---

## 四、出图验收清单（v2.1）

1. **打破半满感**：是否告别了死板的 50:50 切饼构图，呈现出偏边大留白（25:75）、斜贯流动带或自由水晕的现代轻盈感？
2. **明快白瓷 & 手工微细节**：瓷底是否为洁净亮白瓷？色彩是否通透明快（零莫兰迪灰气）？有没有细腻的透明叠色、点彩或边缘微飞沫细节？
3. **器物感与平绘纪律**：14 瓣花边是否柔和且有浅盘立体厚沿？所有图案是否 100% 平绘在清透釉下、无 3D 阴影、无刺眼白窗反光？
4. **产品适配**：盘心附近是否有色块经过？右下 4–5 点钟是否干净留白给「待掌勺」？
