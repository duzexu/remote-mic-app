# macOS 12 本地兼容构建

使用带 Swift 6.2 或更新兼容工具链的 Xcode 构建。此选项仅适用于公开组件，运行目标为 Intel 或 Apple Silicon 的 macOS 12 及以上系统。关闭选项时，原有最低版本保持为 Intel 13 和 Apple Silicon 14。

## 构建和测试

在仓库根目录执行。默认按构建主机架构打包。以下命令把应用放在独立目录，暂不启动。首次构建需能获取公开依赖。

```zsh
export SAYALL_LOCAL_MACOS12=1 SAYALL_PRIVATE_PLATFORM_MODE=public
export RELEASE_VARIANT=apple-silicon  # Intel 目标改为 intel
SAYALL_LOCAL_DEFER_LAUNCH=1 \
SAYALL_LOCAL_APP_TARGET="$PWD/dist/monterey/$RELEASE_VARIANT/SayAll.app" \
  ./scripts/package-local-test-app.sh
./scripts/verify-app.sh "$PWD/dist/monterey/$RELEASE_VARIANT/SayAll.app"
./scripts/test-driver-naming.sh
swift test --disable-keychain --filter 'MontereyCompatibilityTests|VirtualMicrophoneInstallationTests|LoginItemServiceTests|ComposerFocusRequestTests|OnboardingFlowTests'
```

打包脚本将同架构的虚拟麦克风驱动和安装脚本封装在应用中。自用签名仅供本地测试。交叉编译后仍需在目标机器验证启动、授权和录音。

## 验收要点

1. 检查应用与驱动的架构、签名和最低系统版本。分别在两种架构的 macOS 12 上启动并重启，确认原有设置保留。检查设备卡、统计日历和提示气泡没有裁切。语音测试框在 macOS 12 上为单行，在 macOS 13 及以上可展开至三行。
2. Monterey 的登录项入口应打开系统偏好设置，由用户手动添加。macOS 13 及以上继续使用系统注册接口。测试聚焦动作的正常完成、取消和超时。
3. 先结束通话和录音。无兼容音频设备时打开主窗口，确认应用先询问再申请管理员授权。安装会重启系统音频服务。已有可用设备时不应自动安装，已有驱动不得覆盖。只在隔离环境验证异常权限、重复副本、链接和安装失败回滚。
4. 取消后可从应用菜单“安装虚拟麦克风…”或向导音频页“安装或修复虚拟麦克风”重试。安装失败后退出并重新打开，缺少设备时应再次提示。“复制设置诊断”中的 `microphone_install_last_result` 只记录上一次安装结果。系统尚未识别输入和输出时不得报告就绪。
5. 按[首次使用流程](FirstRunOnboarding.md)复测设备选择、前后台语音、快速连续按键、首尾音、断连恢复及第三方工具文字上屏。按钮可见、文件写入或脚本成功均不能代替实际收音验证。
