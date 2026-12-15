# Imaging/

> L2 | Parent: [项目规范](../../../../AGENTS.md)

- FoodMaskCleaner.swift 清理食物主体蒙版。
- ImagePipeline.swift 合并本地图片解码与降采样。文件替换或退出账号时撤销缓存与在途解码。
- PhotoMetadataExtractor.swift 从原图 EXIF、GPS 和 TIFF 读取拍摄时间，优先使用原始时区偏移。
- MobileSAM/ 提供主体分割能力。

[PROTOCOL]: Update this header on change, then check AGENTS.md
