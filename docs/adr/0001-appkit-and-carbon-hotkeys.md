# ADR-0001：AppKit 窗口与交互、Carbon 全局热键

- 状态：Accepted

## 背景与约束

截图遮罩、边框微调、跨屏置顶贴图、鼠标穿透、滚轮缩放与输入法文字编辑都依赖精确的原生窗口和事件行为。工具需要全局 F1/F3 热键，但不希望为普通快捷键申请辅助功能权限。最低部署版本为 macOS 14.0。

## 决定

- 核心交互窗口使用 AppKit；普通表单/设置页可按局部需要嵌入 SwiftUI。
- 静态屏幕截图使用 ScreenCaptureKit 的 `SCScreenshotManager` 单帧 API。
- 全局快捷键使用 Carbon `RegisterEventHotKey`；截图会话内按键交给 key window 处理。
- 默认使用统一会话状态机（由 `CaptureManager` / `CaptureSession` 与对应测试守护）管理会话，不引入重型全局状态框架。

## 后果与取舍

获得直接、可预测的窗口层级、鼠标事件和 Retina 行为，也避免了全局事件流权限。代价是需要显式管理 NSWindow 生命周期、key window 焦点和 AppKit 回调。放弃纯 SwiftUI 窗口体系和跨平台 UI 抽象，因为本项目只服务 macOS 且交互高度平台相关。
