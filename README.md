# NotesAlignFont

面向 Apple 备忘录（Notes）的 TrollStore dylib 插件，支持：

- 备忘录文章内容**左右两端对齐**（justify）；
- 从**本地字体文件**替换文章内容字体（保留原字号与粗 / 斜体特征）。

目标设备：iPhone Xs Max（A12 / arm64），iOS 16.1，TrollStore 环境。
纯 Objective-C 运行时方法替换实现，不依赖 CydiaSubstrate / ElleKit，可直接作为独立 dylib 注入。

## 编译产物

GitHub Actions（macos-14 + Theos）自动编译，发布到 Release：

- 产物：`NotesAlignFont.dylib`（arm64，iOS 16.0+）
- Release 地址：https://github.com/ChenYuyuan0417a/NotesAlignFont-Tweak/releases

## 安装

1. 用 TrollStore 兼容的 dylib 注入器（如 TrollFools / Misaka 等支持系统 App 注入的工具），把 `NotesAlignFont.dylib` 注入「备忘录」。
2. 重启备忘录进程后生效。

## 放置自定义字体

插件按以下顺序扫描字体目录（支持 `.ttf` / `.otf` / `.ttc`）：

1. 备忘录 App Group 容器：`group.com.apple.notes/AlignFont/`
2. 备忘录沙盒：`Documents/AlignFont/`
3. 注入 dylib 同级目录：`AlignFont/`

- 目录内只有一个字体文件时，自动选用该字体。
- 多个字体时，在同目录新建 `fontname.txt`，写入目标字体的 PostScript 名称（例如 `PingFangSC-Regular`）即可指定。
- 更换字体后，需要彻底关闭并重新打开备忘录，让插件重新注册字体。

## 说明

- 对齐与字体替换作用于备忘录正文的显示文本与新输入文字，不修改备忘录原始存储数据。
- 标题、列表、附件等段落沿用其原有字号层级，仅字体与段落对齐被统一处理。
