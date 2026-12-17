# MobileSAM / SAMKit 资源与许可记录

本目录的三项运行时资源复制自本工作区的
`demo code/ios-sample/SAMKitDemo/`：

- `mobile_sam_encoder.mlpackage`
- `mobile_sam_decoder.mlpackage`
- `mobile_sam_prompt_encoder_weights.json`

App 运行时同时依赖 `youpu-mobilesam/runtime/apple` 中的 `SAMKit` product。

## 已核对的上游

- SAMKit 官方仓库：<https://github.com/john-rocky/SamKit>
- 当前本地 `runtime/apple` 与官方 `main` commit
  `a4f7866c0b009628ece6c0c3e72a86ece0405463` 逐文件一致（忽略本机 `.swiftpm` 缓存）。
- MobileSAM Core ML 资源来自 SAMKit 官方 `v1.0.0` Release：
  <https://github.com/john-rocky/SamKit/releases/tag/v1.0.0>
- Release commit：`088b238f9422dc7adecec693998749d92c2072da`。
- 官方 `MobileSAM.zip` SHA-256：
  `0d8d48cb90a48cd860cc3105f54fdeca2a3cb75876a7c936e7243221e3f24681`。
- 本目录三项模型资源已与该压缩包解压内容逐文件比对，一致。
- MobileSAM 官方仓库：<https://github.com/ChaoningZhang/MobileSAM>。

## 许可结论

SAMKit 和 MobileSAM 官方仓库均采用 Apache License 2.0。该许可允许商业使用、修改和以二进制形式分发，不要求公开有谱自身的 Swift 源码，也不需要另行购买商业授权。

发布前仍需完成 Apache 2.0 的再分发义务：

- 在 App 的开源许可页面或随 App 分发的文档中提供 Apache License 2.0 文本；
- 保留适用的版权、专利、商标和署名声明；
- 如果修改了上游文件，标明修改事实；
- 若上游后续发布 `NOTICE`，同步保留其中与本项目有关的内容。

截至本次核对，两个上游仓库根目录均提供 `LICENSE`；SAMKit 的许可证包含 `Copyright 2024 SAMKit Contributors`。许可合规与照片权限、LLM 图片上传告知、隐私政策和 App Store Privacy Details 是相互独立的发布事项。
