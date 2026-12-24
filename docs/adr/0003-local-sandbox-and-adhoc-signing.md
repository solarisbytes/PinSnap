# ADR-0003：本地优先、App Sandbox 与 ad hoc 签名

- 状态：Accepted（沙盒与 ad hoc 签名保留；“不建发布流水线 / 分发渠道未决定”部分由 ADR-0004 更新）

## 背景与约束

当前核心目标是个人本地开发与使用，没有 Apple Developer 付费账号，也不需要对外分发安装包。应用需要屏幕录制权限、全局热键和本地剪贴板/文件能力，但不应把公证或付费证书当成日常开发门槛。

## 决定

- 默认开启 App Sandbox，按需声明最小 entitlements。
- 本地构建、测试与真机权限调试统一使用 ad hoc 签名（`CODE_SIGN_IDENTITY = "-"`，即 Sign to Run Locally）。
- 不启用 Developer ID、Hardened Runtime 分发配置、notarization 或自动更新流水线；这些仅在以后明确决定对外分发安装包时，通过新 ADR 单独决策。
- 分发渠道保持“未决定 / 本地优先”，不提前采用 Sparkle、商店专属逻辑或发布工具链。

## 后果与取舍

无需账号、证书即可直接构建测试，签名 bundle 也能保留 Sandbox 和 entitlement 环境。代价是 ad hoc 二进制重新构建后，macOS TCC 可能因签名身份或二进制哈希变化要求重新授权，需要在系统设置中重新开关/移除旧项。未来若要发布安装包，必须新增发布 ADR 并引入相应签名、公证与更新设计，但不影响现在的代码架构准备。
