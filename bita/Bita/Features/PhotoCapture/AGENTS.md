# PhotoCapture/

> L2 | Parent: [Features](../AGENTS.md)

- BackgroundDissolve.metal 提供主体显露、快门、加载指示器与摆盘提取过渡（默认清透物理水面光学 `edibleCausalRipple`，含 Snell 梯度折射、视差水下焦散、天光高光与菲涅尔水膜；保留 `edibleLiquidRipple`、`edibleLiquidFlow` 与 `edibleStickerLift` 备选）的 GPU 着色器。
- BackgroundDissolveRenderer.swift 以原始画面 UV 采样背景碎片并渲染过渡。
- BackgroundDissolveView.swift 将主体显露过渡装入 SwiftUI。
- CameraPreview.swift 显示相机画面并将对焦触点转换为设备坐标。
- MealDraftReviewOverlay.swift 提供食记多拍模式下单张草稿的原图切换、裁剪与确认精修。
- MealMultiCaptureModel.swift 管理食记多图连拍会话、动态权益上限更新、并发抠图调度与贴纸成品渲染。
- MealMultiCaptureView.swift 装配食记多图连拍取景、SubscriptionManager 连拍张数权限校验、连拍张数胶囊、最上层会员提示宿主、底部缩略图条与确认操作。
- PhotoCaptureCanvas.swift 按共享预览框绘制审核图片，保留全屏取景与主体动画。审核原图用 StickerView。
- PhotoCaptureService.swift 配置镜头、预览、快门、对焦和变焦。Debug 测试在缺少样本时生成照片。
- PhotoCaptureView.swift 装配照片审核和选盘。原图交接提供贴纸请求。主体交接提供裁切边界。
- PhotoCaptureViewSupport.swift 提供单拍和连拍共用的预览框、安全区布局、切换按钮、操作栏、拍照几何、失败文案、控制样式和模型装配。
- PhotoCaptureViewModel.swift 支持暂停主体提取并确认原图。裁剪沿用原图拍摄时刻。
- PhotoCropView.swift 将裁剪框转换为归一化图像区域。
- PhotoImageHandoff.swift 在相机关闭时将确认图交接到目标页面。

[PROTOCOL]: Update this header on change, then check AGENTS.md
