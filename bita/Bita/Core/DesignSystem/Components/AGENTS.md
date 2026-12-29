# Components/

> L2 | Parent: [项目规范](../../../../../AGENTS.md)

- StickerPeelEffect.swift 在贴纸局部坐标内形变，再应用旋转、悬浮和投影。
- StickerPeel.metal 合并食记和待掌勺盘图的模切外轮廓，按触点方向计算纸面弯曲和高光。
- LocalImageView.swift 按文件 URL 或食谱引用加载图片。同时提供食物图片尺寸与加载骨架。
- MealDetailNutritionViews.swift 展示食物标题，展开后显示单菜营养与食材明细。食记详情传入编辑回调，拍照预览只读。
- AssetTrayPicker.swift 提供品牌色分类胶囊栏与固定多行可视窗纵向物料网格。
- Button.swift 定义按钮角色、尺寸和按压样式。
- ZoomTransition.swift 使用同一命名空间匹配入口与全屏页面，统一缩放和返回行为。
- CircularNavigationControl.swift 绘制圆形导航控件。
- ConfirmSheet.swift 提供暖纸风格通用底部确认与提示抽屉，替代系统 Alert。
- ProgressiveSheet.swift 提供 progressiveSheet 系统挡位和 dockedBottomSheet 贴底抽屉。贴底抽屉支持内容定高、比例定高和拖拽展开。
- FilterTabs.swift 展示可选标签并回写选择。
- FlowLayout.swift 按可用宽度排列和换行子视图。
- IconButton.swift 绘制图标按钮及其角色样式。
- MasonryGrid.swift 按最短列计算坐标，按视口挂载卡片，并校正实测高度。
- NavigationBackdrop.swift 提供导航背景材质、详情页顶部渐变和底部操作栏羽化背景。
- NavigationBar.swift 提供导航栏、折叠容器和滚动跟踪。原生刷新页用顶部滚动边距定位刷新控件，滚回顶端时展开顶栏。根页面导航栏使用 BrandNavigationBadge，并支持自定义品牌入口。
- PaperTextureBackground.swift 绘制纸张纹理。
- SettingsRow.swift 按设置项类型绘制行。
- ShellCaptureButton.swift 通过 Metal 焙茶胡桃漆器印章 Shader 与陀螺仪绘制快门按钮表面。
- StageTrayScaffold.swift 提供固定顶栏、居中舞台与底部悬浮托盘骨架。
- Stagger.swift 按元素位置驱动入场动画。
- StateView.swift 按状态类型和微立体插画槽位绘制空状态与异常提示。
- Surface.swift 按表面角色绘制背景。
- ToolbarIconButton.swift 绘制工具栏按钮和计数标记。
- WeeklyCalendarStrip.swift 显示按周翻页的日期列表。
- WeeklyCalendarDates.swift 计算周边界、邻周选择和日期限制。

[PROTOCOL]: Update this header on change, then check AGENTS.md
