# PinSnap

PinSnap 是一款基于原生 AppKit 与 ScreenCaptureKit 的轻量级 macOS 截图与贴图工具。目前仓库已完成工程与质量脚手架初始化，尚未实现截图业务功能。

## 环境要求

- macOS 14.0+（开发建议使用较新 macOS 与 Xcode）
- Xcode 16.0+（完整安装，非仅 Command Line Tools）
- Homebrew

本地开发、测试和屏幕录制权限调试默认使用 macOS 本地 ad hoc 签名（Sign to Run Locally），**不需要 Apple Developer 账号或证书**。

## 快速开始

```bash
./Scripts/bootstrap.sh   # 安装 XcodeGen / SwiftLint / SwiftFormat 并生成工程
./Scripts/verify.sh      # 格式检查、严格 lint、静态分析、测试
open PinSnap.xcodeproj

# 或直接使用 Make 封装查看/执行目标
make help
make verify
```

常用命令见 [`docs/ENGINEERING.md`](docs/ENGINEERING.md)。`project.yml` 是工程配置唯一事实源，生成的 `PinSnap.xcodeproj` 不入库。

## 文档

- [产品需求与工程技术规范（修订版）](docs/REQUIREMENTS.md)
- [Swift 工程规范与质量策略](docs/ENGINEERING.md)
- [架构决策记录（ADR）](docs/adr/README.md)
- [AI 代理与开发者协作指南](AGENTS.md)
