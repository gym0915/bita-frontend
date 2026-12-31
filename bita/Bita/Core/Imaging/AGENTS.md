# Imaging/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- CutoutGate.swift 提供支持排队即刻取消的异步并发闸门，控制多图抠图并行度。
- FoodMaskCleaner.swift 清理食物主体蒙版。
- ForegroundInstanceScanner.swift 使用定长数组在 instanceMask 上选择主前景并输出边界。
- PlateImageComposer.swift 按素材原尺寸或指定边长上限合成盘面，输出模切 PNG。
- ImagePipeline.swift 合并本地图片解码与降采样。文件替换或退出账号时撤销缓存与在途解码。
- MaskSmoothing.swift 对 Vision 蒙版执行高斯平滑、对比度收紧与轻微内缩去晕。
- PlateImageComposer.swift 校验可食图，通过双源加载器读取内置或云端/已下架器皿图并合成餐盘贴纸。
- PhotoMetadataExtractor.swift 从原图 EXIF、GPS 和 TIFF 读取拍摄时间，优先使用原始时区偏移。
- StickerCutoutPipeline.swift 提供无 actor 并发抠图管线，执行降采样、Vision 分割、平滑与 ROI 裁切。
- MobileSAM/ 提供主体分割能力。

[PROTOCOL]: Update this header on change, then check AGENTS.md
